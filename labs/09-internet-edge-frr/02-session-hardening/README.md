# Hardening BGP sessions

## Scenario

You run `edge` (Autonomous System (AS) 65001). Your customer `cust` (AS 65010) connects to you directly, and you peer
with `far` (AS 65002). Somewhere behind `far` sits `mallory`, two router hops away from you, who
would like to knock your customer offline.

Your Border Gateway Protocol (BGP) sessions work, and that's the problem: they trust whatever arrives. In this lab you'll
attack your own session from `mallory`, then close the holes one at a time. You'll also clean up
what your customer sends you, because the customer's router is sloppy too.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | you (FRR) | 65001 | lo `10.255.0.1`; eth1 `10.0.1.0/31` → cust; eth2 `10.0.2.0/31` → far; eth3 `192.168.1.1/24` → client |
| `cust` | your customer (FRR) | 65010 | lo `10.255.0.10`; eth1 `10.0.1.1/31`; eth2 `203.0.113.1/24` → office |
| `far` | a peer (FRR) | 65002 | lo `10.255.0.2`; eth1 `10.0.2.1/31`; eth2 `198.51.100.1/24` |
| `mallory` | attacker behind far | | `198.51.100.66` |
| `client`, `office` | hosts | | `192.168.1.10`, `203.0.113.10` |

The lab uses the documentation ranges (`203.0.113.0/24`, `198.51.100.0/24`) as stand-ins for
public space. On the real Internet you would filter those too.

## Concepts for this lab

Border Gateway Protocol (BGP) runs over an ordinary Transmission Control Protocol (TCP) connection
to port 179. Securing the routes inside BGP (with Resource Public Key Infrastructure (RPKI) or
roles) does not help if an attacker can knock the underlying TCP session down or inject bogus
address space. This lab builds four layers of session and edge hygiene.

### Blind TCP RST injection and exact-sequence checks

Any TCP endpoint closes a connection immediately when it receives a segment with the **Reset
(RST)** flag set and a valid 4-tuple (source Internet Protocol (IP) address, destination IP
address, source port, destination port) plus an acceptable sequence number. Original TCP accepted
any `RST` whose sequence number fell anywhere inside the receive window, making blind off-path
guessing practical against long-lived BGP sessions (Request for Comments (RFC) 4953). Modern stacks
implement RFC 5961 §3: a `RST` is accepted immediately only if its sequence number matches the
**exact** next expected byte (`RCV.NXT`); an in-window but non-exact `RST` triggers a Challenge
Acknowledgement (ACK) instead of an immediate teardown. Even with RFC 5961, an attacker who learns
or guesses the sequence number can still kill an unprotected session.

### Generalized TTL Security Mechanism (GTSM, RFC 5082)

Classic external BGP (eBGP) sends packets with Time to Live (TTL) `1` so they cannot travel past a
directly connected link. That prevents *your* packets from going far, but does nothing to stop a
remote attacker from sending packets *to* you. **GTSM** (RFC 5082 §3) flips the logic:

- Both directly connected peers send BGP packets with **TTL `255`** (the maximum 8-bit value).
- Each receiver requires incoming packets on that session to arrive with `TTL ≥ 255 - hops + 1`.
  For a 1-hop directly connected peer (`hops 1`), the minimum accepted TTL is **`255`**.

Because every router along a path decrements TTL by `1` and no router can increment it, an
off-path attacker even one router away can never deliver a packet with TTL `255` (at best it
arrives with `254`). On Linux/FRR, `ttl-security hops 1` installs the `IP_MINTTL` socket option in
the kernel, discarding low-TTL packets before TCP processes them and incrementing
`TcpExtTCPMinTTLDrop` in `nstat`.

### TCP-MD5 (RFC 2385) and TCP Authentication Option (TCP-AO) (RFC 5925)

GTSM proves a packet came from the local link; cryptographic authentication proves it came from
the legitimate peer.

- **TCP-MD5** (RFC 2385) adds **TCP Option 19** (18 bytes: kind `19`, length `18`, and a 16-byte
  Message Digest 5 (MD5) hash computed over the IP pseudo-header, TCP header, payload, and a
  shared secret password). Any segment with a missing or wrong digest is silently dropped by the
  kernel, incrementing `TcpExtTCPMD5NotFound` (missing option) or `TcpExtTCPMD5Failure` (wrong
  digest) in `nstat`. Because MD5 is weak and changing the single key breaks the session, TCP-MD5
  is rarely rotated in production.
- **TCP Authentication Option (TCP-AO)** (RFC 5925, RFC 5926) replaces TCP-MD5 with **TCP Option
  29**, supporting modern Message Authentication Codes (such as HMAC-SHA-1-96 and AES-128-CMAC-96)
  and carrying a **KeyID** and **RNextKeyID** field so peers can roll to a new key without
  resetting the BGP session.

```figure
type: header
title: TCP MD5 Signature option, kind 19 (RFC 2385 §3)
fields:
  - {name: Kind, bits: 8, value: 19, about: "19 means MD5 Signature"}
  - {name: Length, bits: 8, value: 18, about: "Whole option in bytes"}
  - {name: MD5 Digest, bits: 128, highlight: true, about: "MD5 over the TCP pseudo-header, header, data and the shared password"}
```

### Bogons, martians and prefix-list evaluation

A **bogon** is an IP prefix that should never appear in the public Internet routing table:
unallocated space, or special-purpose blocks reserved by RFC 6890 — including `0.0.0.0/0`
(default), `0.0.0.0/8` ("this host"), `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16` (private
RFC 1918), `100.64.0.0/10` (Carrier-Grade Network Address Translation (CGNAT), RFC 6598),
`127.0.0.0/8` (loopback), `169.254.0.0/16` (link-local), and `224.0.0.0/3` (multicast and
reserved). Edge routers also drop IPv4 prefixes longer than `/24` to prevent de-aggregation leaks
(RFC 7454 §6).

An FRR `ip prefix-list` evaluates entries in ascending sequence order and stops at the first
match, ending with an **implicit deny**. Note that `0.0.0.0/0 le 24` matches *every* prefix from
`/0` through `/24` — including the default route `0.0.0.0/0` — so `0.0.0.0/0` must be denied
explicitly at an earlier sequence number.

### Reading the `show` and `nstat` output in this lab

- `tcpdump -S` prints **absolute** (not relative) TCP sequence (`seq`) and acknowledgement (`ack`)
  numbers; `ack` is the exact next sequence number `edge` expects from `cust`.
- `show bgp neighbors <ip>` shows `BGP state`, `Last reset` and, once MD5 is active,
  `Peer Authentication Enabled`. FRR doesn't print the GTSM setting there; look for
  `neighbor <ip> ttl-security hops 1` in `show running-config`.
- `nstat -az` displays Linux kernel Simple Network Management Protocol (SNMP) / TCP counters (`TcpExtTCPMinTTLDrop` for GTSM drops,
  `TcpExtTCPMD5NotFound` for missing MD5 signatures).
- `received-routes` shows the pre-policy Adj-RIB-In (what the neighbour sent); `routes` shows the
  post-policy accepted routes.

## Before you start

- `bgp-ebgp-fundamentals-fsm-session-frr`: the BGP session runs over Transmission Control Protocol (TCP) port 179.
- `inet-route-leaks-frr`: filtering what a customer may send you.

## Part 1 — A BGP session is just a TCP connection

### The problem

Under BGP is an ordinary TCP connection. TCP will tear a connection down for a single **RST**
(reset) segment, if it carries the right addresses, ports and a sequence number the receiver
expects. Nothing in plain TCP proves who sent it.

So anyone who can get a packet to your router can try to forge one. They don't need to see the
traffic. If they guess right, your session drops and every route on it is withdrawn.

### A real one

In 2004, researcher Paul Watson showed that guessing was far easier than people assumed. A
receiver accepts any sequence number inside its window, which shrinks the search enormously for a
long-lived BGP session with fixed, well-known ports. Vendors and Internet Service Providers (ISPs) rushed to protect BGP
sessions, and the IETF documented the defences (Request for Comments (RFC) 4953). Linux and others now accept a reset
only at the exact next sequence number (RFC 5961), but that only raises the bar.

### What if mallory guessed right?

**Predict:** `mallory` sits two hops away behind `far` on `eth2`, not on `cust`'s link (`eth1`). If `mallory` sends a forged TCP RST claiming to be from `10.0.1.1` with the right ports and sequence number, will `edge` drop it or tear down `cust`'s session?

In this lab you'll cheat for mallory, reading the numbers off `edge` that a real attacker would
have to guess. On `edge`'s **Shell** tab, catch one packet from the session:

```bash on:edge
tcpdump -S -c1 -nni eth1 'src 10.0.1.0 and dst 10.0.1.1 and tcp port 179 and tcp[tcpflags] & tcp-push != 0' &
sleep 1; vtysh -c 'clear bgp ipv4 unicast 10.0.1.1 soft out' >/dev/null; wait
```

```text
IP 10.0.1.0.60126 > 10.0.1.1.179: Flags [P.], seq 1694675178:1694675407, ack 3322873599, ...
```

Read it as `10.0.1.0.<edge port> > 10.0.1.1.<cust port>`, and the `ack` value is the sequence
number `edge` expects next from `cust`. Here: edge port `60126`, cust port `179` (whichever side
opened the connection has the random port), next sequence `3322873599`. Your numbers will differ.
Now send **one** forged reset from mallory, with *your* numbers in the order cust port, edge port,
sequence. Be quick: every keepalive `cust` sends moves the number on by 19 bytes.

```bash on:mallory
rst-inject 179 60126 3322873599
```

```on:edge
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show bgp neighbor 10.0.1.1
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
  BGP state = Idle
  Last reset 00:00:01,  Peer closed the session (n/a)
```

```show
title: One forged packet ends the session
text: Mallory sends a reset that claims to come from cust. edge believes it and closes the connection.
simulate:
  - {path: [mallory, far, edge], label: "RST src 10.0.1.1 (forged)", color: "#c92a2a", speed: 600}
  - {from: edge, to: cust, label: "session gone", at: 1.6, color: "#c92a2a"}
```

### What happened

`edge` received a reset with the right addresses, ports and sequence number, and closed the
connection, exactly as TCP is designed to. It never asked *where the packet came from*. The
forged reset arrived on the wrong interface, from two hops away, and nothing checked.

Run `show bgp neighbors 10.0.1.1` again a few seconds later and the reason changes to
`Notification received (Cease/Connection Collision Resolution)`. `cust` never saw the reset, so
it still believes the old session is up, and it turns away `edge`'s new connection (RFC 4271
§6.8). The session only comes back once `cust` notices its old connection is dead: here, about a
minute of outage from one forged packet. An attacker can repeat it all day.

## Part 2 — GTSM: only a neighbor can send TTL 255

### The idea

Every Internet Protocol (IP) packet carries a **TTL** (time to live). Each router it crosses subtracts one, and no
router can add any back. Think of it as a fuel gauge: a packet that leaves with a full tank of 255
and crosses no routers arrives full. Anything that travelled further arrives with less.

**GTSM** (Generalized TTL Security Mechanism, RFC 5082) uses that. Both neighbors send their BGP
packets with TTL 255, and each one accepts only packets that arrive with 255. Mallory can send TTL
255 too, but `far` burns one on the way, so it arrives with 254 and is dropped before TCP ever sees
it. The check costs nothing and can't be forged.

```mermaid
flowchart TD
  A["cust sends BGP (TTL 255)"] --> B["Arrives at edge with TTL 255 -> Accepted"]
  C["mallory sends forged RST (TTL 255)"] --> D["far decrements TTL to 254"]
  D --> E["Arrives at edge with TTL 254 -> Dropped"]
```

**Predict:** you turn on GTSM on `edge` only. What happens to the session?

**Task 1.** Enable GTSM on `edge`:

```on:edge
configure terminal
router bgp 65001
 neighbor 10.0.1.1 ttl-security hops 1
end
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.1.1 ttl-security hops 1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

The session drops and stays down:

```text
  BGP state = Active
  Last reset 00:00:04,  Waiting for peer OPEN (n/a)
```

Look at what `cust` sends:

```bash on:edge
timeout 70 tcpdump -c1 -nvi eth1 'tcp port 179 and src 10.0.1.1'
```

```text
IP (tos 0xc0, ttl 1, id 39045, offset 0, flags [DF], proto TCP (6), length 64)
    10.0.1.1.42126 > 10.0.1.0.179: Flags [.], ...
```

`ttl 1`. Like most routers, FRR sends single-hop eBGP packets with TTL 1, the classic default.
`edge` now wants 255, so its kernel drops every packet from `cust` before BGP sees it. GTSM only
works when both ends turn it on.

Now finish Task 1 on `cust`:

```on:cust
configure terminal
router bgp 65010
 neighbor 10.0.1.0 ttl-security hops 1
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65010
     neighbor 10.0.1.0 ttl-security hops 1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

The session comes back within about 30 seconds, the next time one side retries the connection.
Check with `show bgp summary`, then capture both directions:

```bash on:edge
timeout 70 tcpdump -c2 -nvi eth1 'tcp port 179' | grep ttl
```

```text
IP (tos 0xc0, ttl 255, id 27335, offset 0, flags [DF], proto TCP (6), length 356)
IP (tos 0xc0, ttl 255, id 34204, offset 0, flags [DF], proto TCP (6), length 52)
```

### What happened

One line on each end did two jobs. `ttl-security hops 1` makes the router **send** every BGP
packet on that session with TTL 255, and tells the kernel to **accept** only packets that arrive
with at least 255 (255 − hops + 1). It covers both connections a router opens and connections it
accepts, so it doesn't matter which side dials first.

Notice the order of events: GTSM on one side only is not "half protected", it's an outage. In a
real network you agree a change window with the customer and turn it on at both ends together.

### Run the attack again

Repeat the capture and `rst-inject` from Part 1 with fresh numbers, then:

```bash on:edge
nstat -az TcpExtTCPMinTTLDrop
```

```on:edge
show bgp neighbors 10.0.1.1
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show bgp neighbor 10.0.1.1
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

The session is still `Established`, and the kernel's MinTTL drop counter went up by one. The forged
reset arrived with TTL 63 (mallory's 64, minus one at `far`) and was discarded before TCP saw it.

<details class="deeper"><summary>Going deeper: what GTSM does and doesn't cover in FRR</summary>

FRR applies the TTL check with the kernel's `IP_MINTTL` option on the session's own socket. A
spoofed Synchronise (SYN) segment aimed at the *listening* socket still gets a SYN-ACK in this lab, sent to the real
`cust`, which ignores it. A blind attacker never sees that reply, so it can't complete a
connection, but GTSM here doesn't stop SYN floods against port 179. That's the job of a
control-plane filter: an infrastructure Access Control List (ACL) or control-plane policing on
most routers, and iptables/nftables on Linux hosts. A filter on source address alone is easy to fool by spoofing; TTL is not.

</details>

## Part 3 — TCP-MD5 and the TCP Authentication Option (TCP-AO): sign every segment

### The idea

GTSM proves a packet came from next door. Authentication proves it came from *your neighbor*,
using a secret only the two of you know. With **TCP-MD5** (Message Digest 5, RFC 2385), every TCP segment carries a
signature made from the packet and a shared key. A packet without a valid signature is dropped,
however good its TTL or sequence number.

It's the difference between "this letter was hand-delivered" (GTSM) and "this letter has my
neighbor's signature" (MD5). You want both: GTSM is free and stops distant attackers; MD5 stops
anyone, even on the same link, who doesn't have the key.

```mermaid
flowchart TD
  A["TCP segment arrives"] --> B["Kernel computes MD5(segment + shared key)"]
  B --> C{"Matches TCP Option 19?"}
  C -->|yes| D["Pass segment to BGP"]
  C -->|no or missing| E["Drop silently (TCPMD5NotFound)"]
```

**Predict:** when you enable TCP-MD5 on `edge` before configuring the key on `cust`, what happens to the BGP session, and where will you see the drops?

**Task 2.** Configure the same key on both ends. On `edge`:

```on:edge
configure terminal
router bgp 65001
 neighbor 10.0.1.1 password nf-lab-md5-key
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.1.1 password nf-lab-md5-key
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/bgp-cr-book-m-n/neighbor_password.html
```

The session drops: only one side has the key. Watch the kernel reject `cust`'s unsigned packets:

```bash on:edge
nstat -az | grep MD5
```

```text
TcpExtTCPMD5NotFound            16                 0.0
TcpExtTCPMD5Unexpected          0                  0.0
TcpExtTCPMD5Failure             0                  0.0
```

`show bgp neighbors 10.0.1.1` on `edge` says why the session went: `Notification sent
(Cease/Other Configuration Change)`. FRR resets a session itself when you change its password,
because the key is set on the TCP socket.

Now give `cust` the key. On FRR it's a neighbor setting, the same as on `edge`:

```on:cust
configure terminal
router bgp 65010
 neighbor 10.0.1.0 password nf-lab-md5-key
end
```


### What happened

`TCPMD5NotFound` counts segments that arrived *without* a signature on a connection that requires
one. They are dropped in the kernel, below BGP, so the router logs nothing. That counter is the
first thing to check when an authenticated session won't come up. Once both keys match, look at
`show bgp neighbors 10.0.1.1`: it shows `Peer Authentication Enabled`.

**What if** you remove GTSM now, so only MD5 protects the session, and repeat the attack? The
session survives: the forged reset has no valid signature.

### Why MD5 is not the end

TCP-MD5 is from 1998. MD5 is a weak hash, and the bigger operational problem is that changing the
key breaks the session, so many networks never rotate it. **TCP-AO** (TCP Authentication Option,
RFC 5925) replaces it with stronger algorithms (RFC 5926) and several keys at once, so you can
roll to a new key without a reset. FRR 10.4 doesn't support it, so this lab can't run it. Where a
router does, the keys usually live in a keychain, each with its own KeyID, so both ends can hold
the old and the new key during the change.

## Part 4 — Bogons: what a customer should never send

### The idea

Some address space must never appear in the Internet's routing table: private ranges, shared
address space, loopback, multicast, and a **default route**. These are **bogons**. A customer
announcing them is always a mistake, and accepting one can be dangerous. A default route from a
customer, for instance, tells your router to send it any traffic you don't otherwise know how to
deliver.

Prefix length matters too. Most networks refuse anything longer than a /24 for IPv4. In April 1997
a small ISP, AS 7007, accidentally de-aggregated much of the Internet into /24s and announced them
as its own. More-specific routes win, so a large part of the Internet's traffic headed for AS 7007
for hours.

Look at what `cust` sends you today:

```on:edge
show bgp ipv4 unicast neighbors 10.0.1.1 received-routes
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *> 0.0.0.0/0        10.0.1.1                 0             0 65010 i
 *> 10.0.1.0/31      10.0.1.1                 0             0 65010 ?
 *> 10.20.0.0/16     10.0.1.1                 0             0 65010 ?
 *> 10.255.0.10/32   10.0.1.1                 0             0 65010 ?
 *> 100.64.0.0/10    10.0.1.1                 0             0 65010 ?
 *> 203.0.113.0/24   10.0.1.1                 0             0 65010 ?
 *> 203.0.113.128/26 10.0.1.1                 0             0 65010 ?

Total number of prefixes 7
```

`cust` redistributes all its connected and static routes into BGP (origin `?`, incomplete) and
sends you a default route with `default-originate` (origin `i`). Only `203.0.113.0/24` belongs in
your table. The rest are a default route, private space, Carrier-Grade Network Address Translation (CGNAT)
space (`100.64.0.0/10`), a /26, and the customer's own link and loopback addresses.

```mermaid
flowchart TD
  A["Route from cust"] --> B{"Default 0.0.0.0/0 or RFC 6890 bogon?"}
  B -->|yes| C["Deny"]
  B -->|no| D{"Prefix length <= /24?"}
  D -->|yes| E["Permit (e.g. 203.0.113.0/24)"]
  D -->|no| C
```

**Predict:** why does `CUST-IN` need an explicit `deny 0.0.0.0/0` at sequence 5 before `permit 0.0.0.0/0 le 24` at sequence 100?

**Task 3.** Filter the customer session: deny the bogon ranges, then allow anything up to /24.

```on:edge
configure terminal
ip prefix-list CUST-IN seq 5 deny 0.0.0.0/0
ip prefix-list CUST-IN seq 10 deny 0.0.0.0/8 le 32
ip prefix-list CUST-IN seq 15 deny 10.0.0.0/8 le 32
ip prefix-list CUST-IN seq 20 deny 100.64.0.0/10 le 32
ip prefix-list CUST-IN seq 25 deny 127.0.0.0/8 le 32
ip prefix-list CUST-IN seq 30 deny 169.254.0.0/16 le 32
ip prefix-list CUST-IN seq 35 deny 172.16.0.0/12 le 32
ip prefix-list CUST-IN seq 40 deny 192.168.0.0/16 le 32
ip prefix-list CUST-IN seq 45 deny 224.0.0.0/3 le 32
ip prefix-list CUST-IN seq 100 permit 0.0.0.0/0 le 24
route-map CUST-IN permit 10
 match ip address prefix-list CUST-IN
exit
router bgp 65001
 address-family ipv4 unicast
  neighbor 10.0.1.1 route-map CUST-IN in
 exit-address-family
end
show bgp ipv4 unicast neighbors 10.0.1.1 routes
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  203.0.113.0/24   10.0.1.1                 0             0 65010 ?

Displayed 1 routes and 3 total paths
```

If you run it in the same second as the change, the rejected routes may still be listed with
`Ru` (`R`, Removed) while FRR withdraws them; run it again.

### What happened

`received-routes` still lists all seven (that's what the customer *sent*), while `routes` lists
only `203.0.113.0/24` (what you *accepted*). `0.0.0.0/0` needs its own exact deny, because
`permit 0.0.0.0/0 le 24` would otherwise match it.

A bogon list is the floor, not the ceiling. The stronger filter is the one from `inet-02`: accept
only the prefixes this customer actually holds. The bogon list catches what that list misses, on
every session, including peers.

## Implementation notes

- **FRR 10.4 supports TCP-MD5 (`password`) but not TCP-AO.** GTSM is applied to the session's own
  socket with `IP_MINTTL`; drops show in `nstat` as `TcpExtTCPMinTTLDrop`. `ttl-security hops 1`
  sets the outgoing TTL to 255 on connections the router opens and on those it accepts.
- **Changing `password` resets the session** (`Cease/Other Configuration Change`), because the
  key lives on the TCP socket.
- **A forged reset costs about a minute here.** The far end never sees the reset, keeps its old
  session, and refuses the new connection as a collision until it notices the old one is dead.
- **`cust` is sloppy on purpose.** It redistributes connected and static routes and sends a
  default route. Its export route-map only stops it from echoing your own routes back to you, and
  a route-map denies its management interface `eth0`, which is a lab artefact.

## Verify

```console
labctl check inet-session-hardening-frr
```

## Further consideration

1. GTSM needs both ends. You have 400 customer sessions on routers you don't control. How would
   you roll GTSM out without breaking anyone, and how would you find the ones that can't do it?
2. Many operators argue that TCP-MD5 on eBGP causes more outages (mismatched or lost keys) than it
   prevents. When is it worth it, and what would make TCP-AO change that calculation?
3. Should a bogon list live on every router or in a central policy system? How do you keep it
   current as IANA reassigns space?
4. GTSM stops attackers more than one hop away. Who is left, and what protects you from them?

## Reference

- [RFC 4953](https://www.rfc-editor.org/rfc/rfc4953): spoofed reset attacks against long-lived TCP sessions such as BGP (Part 1)
- [RFC 5961 §3](https://www.rfc-editor.org/rfc/rfc5961#section-3): exact-sequence RST handling (Part 1)
- [RFC 5082 §3](https://www.rfc-editor.org/rfc/rfc5082#section-3): GTSM, send TTL 255 and accept only 255 for directly connected peers (Part 2)
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385): TCP-MD5 signature option (Part 3)
- [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925) and [RFC 5926](https://www.rfc-editor.org/rfc/rfc5926): TCP-AO and its algorithms (Part 3)
- [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890): the special-purpose address registries behind bogon lists (Part 4)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `ttl-security`, `password`, `default-originate`, prefix-lists (Tasks 1–3)
- Wikipedia, [AS 7007 incident](https://en.wikipedia.org/wiki/AS_7007_incident): the 1997 de-aggregation leak (Part 4)
