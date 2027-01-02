# Protecting the router itself: infrastructure ACLs and control-plane policing

## Introduction

**What it is.** Almost every packet a router sees passes through it. A small share is addressed to
the router itself: routing protocol messages, logins, pings of its own addresses. Those go to its
general-purpose processor, the Central Processing Unit (CPU), where everything the router *is*
runs, and the hardware behind it is more easily overwhelmed than the forwarding path
(Request for Comments (RFC) 6192, [§1](https://www.rfc-editor.org/rfc/rfc6192.html#section-1)). Protecting it takes
two layers: an **infrastructure Access Control List (ACL)** that lets through only what the router
needs, from whom it needs it, and **control-plane policing** that caps how much of the rest may
reach the processor at all.

**Where it came from.** The two layers come from RFC 6192, "Protecting the
Router Control Plane", which starts from the point that the control plane must stay stable whatever
the traffic load to and from the device (§1). RFC 6192 (March 2011) was written by Dave Dugal of Juniper Networks with Carlos Pignataro and Rodney
Dunn of Cisco Systems. The RFC gives its examples in Cisco and Juniper
syntax (Appendix A), and asks that other platforms translate them "in a manner that preserves
the semantics", which is the spirit of this lab's vendor table
([RFC 6192 §1 and §2](https://www.rfc-editor.org/rfc/rfc6192.html#section-1)).

**Where this lab fits.** It brings the module's tools together on traffic aimed at the router:
the filters of `services-acls`, and the Secure Shell (SSH) and monitoring traffic that
`services-device-management` and `services-logging-snmp` set up, which the router must keep
answering. `services-reading-management-plane` introduced the idea in a fold. `services-ptp` comes
next, then the module's troubleshooting lab.

## Before you start

- `services-acls-frr`: how an Access Control List (ACL) is read, and connection tracking.
- `services-device-management-frr`: Secure Shell (SSH) logins to a router.
- From the primers on the Border Gateway Protocol (BGP) and Open Shortest Path First (OSPF): what a
  BGP session and an OSPF adjacency are.
- `services-reading-management-plane` is the background reading.

## Scenario

`r1` is a company's border router. It speaks the Border Gateway Protocol (BGP) to its Internet provider (`isp`) and Open Shortest
Path First (OSPF) to the core router `r2`, behind which sit a web server (`srv`) and the operations network: the engineer's
laptop (`admin`) and the monitoring server (`mon`). Today `r1` answers anyone: its SSH server, its
BGP port and its pings are open to the whole Internet, and someone out there (`attacker`) has
noticed.

`r1` is a Linux router running FRR, so its filter is nftables. You'll watch a cheap attack lock
the engineer out of `r1`, then write the two defenses every router's own processor needs: an infrastructure ACL that lets in only what `r1` needs from whom it
needs it, and a policer that caps what's left. Through all of it, `srv`'s web page must stay
reachable from the Internet: transit traffic is not the filter's business.

| Node | Role | Interfaces |
|---|---|---|
| `attacker` | a host on the Internet | eth1 `198.51.100.10/24`, gateway `.1` |
| `isp` | the Internet provider (FRR, Autonomous System (AS) 65002) | eth1 `10.0.1.1/31` → r1; eth2 `198.51.100.1/24` |
| `r1` | border router (FRR, Linux), AS 65001 | eth1 `10.0.1.0/31` → isp; eth2 `10.0.2.0/31` → r2; lo `10.255.0.1/32` |
| `r2` | core router (FRR) | eth1 `10.0.2.1/31` → r1; eth2 `192.168.2.1/24` srv; eth3 `192.168.10.1/25` admin; eth4 `192.168.10.129/25` mon; lo `10.255.0.2/32` |
| `srv` | web server | eth1 `192.168.2.10/24` |
| `admin` | engineer's laptop, operations network | eth1 `192.168.10.10/25` |
| `mon` | monitoring server, operations network | eth1 `192.168.10.130/25` |

The operations network is `192.168.10.0/24`, split into two halves on `r2`. `r1` announces its
loopback and `192.168.2.0/24` to `isp` and learns `198.51.100.0/24`; OSPF gives `r2` a default route
through `r1`.
## Concepts for this lab

`services-reading-management-plane` introduced the three planes and, in a fold, control-plane
protection. This lab builds it, so everything it uses is explained again here.

### Through the router, or to it

Almost every packet a router sees is **transit** traffic: it arrives on one interface and leaves on
another, and the router only reads its destination address and picks a next hop. A small share is
addressed **to the router itself**: a BGP message from a neighbor, an OSPF hello, an SSH login, a ping of one of its own addresses.
The router can't forward those; a program on the router has to read and answer them.

Think of a post office. Most letters go straight through the sorting machine to another town. A few
are addressed to the post office itself, and a clerk at the counter has to open each one. The
sorting machine handles millions a day; the clerk handles a few hundred. Anyone who wants to stop
the post office doesn't jam the machine: they post ten thousand letters to the clerk.

| Traffic | Example in this lab | Who handles it |
|---|---|---|
| transit | the attacker fetching `srv`'s web page through `r1` | the forwarding path |
| control plane | BGP between `r1` and `isp`, OSPF between `r1` and `r2` | routing processes on the router's processor |
| management plane | `admin` logging in to `r1` with SSH, `mon` pinging `r1` | SSH server, ping replies, on the same processor |

### The processor is the narrow part

A hardware router forwards transit traffic in its forwarding plane. Packets for the router itself are handed ("punted") to its general-purpose processor, the Central Processing Unit (CPU): on a Cisco router with a route processor, the forwarding plane applies a control-plane policy before punting packets to the active route processor ([Cisco, Control Plane Policing](https://www.cisco.com/en/US/docs/ios-xml/ios/qos_plcshp/configuration/xe-3s/qos-plcshp-ctrl-pln-plc.html)).

Everything the router *is* runs on that processor: the routing protocols, the command line, the SSH server. Cisco describes policing it as a way to "maintain packet forwarding and protocol states despite an attack or heavy traffic load".

SR Linux calls its filter for these packets a Control Plane Module (CPM) filter. Its rules are evaluated against all traffic that terminates locally on the router ([Nokia, ACL guide](https://documentation.nokia.com/srlinux/25-10/books/acl-policy-based-routing/access-control-lists.html)).

Request for Comments (RFC) 6192, "Protecting the Router Control Plane", describes the defense in two layers, and this lab
builds both:

1. **Filter** traffic to the router by source, protocol and port: allow what the router needs,
   from whom it needs it, and drop the rest.
2. **Rate-limit** what's left, so even allowed traffic can only use a bounded share of the
   processor.

The RFC's starting point is the narrow processor above: "It is imperative that the router control plane remain stable regardless of
traffic load to and from the device", and the control-plane hardware "is more susceptible to being
overwhelmed by a Denial-of-Service (DoS) attack" ([RFC 6192 §1](https://www.rfc-editor.org/rfc/rfc6192.html#section-1)).

<details class="deeper"><summary>Going deeper: why the platform here can't show a CPU falling over</summary>

PYITE's routers are containers on one virtual machine (VM). Their "processor" is the VM's, and the
lab's traffic budget caps any attack at 500 packets a second, so a flood big enough to overwhelm a real router's processor can't be built here. What *can* be measured is how many packets reach the router's own
software, which answers come back, and one resource that is small on a router: the SSH server's slots for logins in progress. Part 1 uses that one.

</details>

### Infrastructure ACL: a filter for the router's own addresses

An **infrastructure ACL (iACL)** is an ordinary ACL, as in `services-acls`, aimed
at a narrow target: the network's own equipment. Cisco's design guide gives it four parts, in this
order:

1. drop packets whose *source* claims to be one of your own infrastructure addresses (spoofed);
2. permit exactly the traffic your routers need: BGP from the configured neighbor, OSPF from the
   core link, SSH from the operations network, ICMP (Internet Control Message Protocol) for
   troubleshooting;
3. deny everything else addressed to the routers;
4. permit everything else: **transit traffic must pass untouched**.

Part 4 matters as much as the others. The iACL is about the router's own addresses; a customer's web
traffic through the router isn't its business, and a list that blocks it is an outage.

There are two places to put such a list. Cisco's guide puts it on the **edge interfaces** of the
network, inbound, matching destinations in the infrastructure address block, so junk is dropped
before it reaches any router. A **receive filter**, in front of one router's processor, protects
that router whatever interface the packet came in on, and needs no list of the network's addresses:
"addressed to me" is the match. This lab writes the second kind, which each platform has under some name:

| Platform | Name | Where it sits |
|---|---|---|
| SR Linux | CPM filter (`acl-filter cpm`) | `system control-plane-traffic input` |
| Linux (FRR) | an nftables chain on the `input` hook | packets "delivered to the local system" |
| Cisco IOS-XE | Control Plane Policing (CoPP) | `control-plane`, `service-policy input` |
| Junos | a firewall filter on the loopback interface | `interfaces lo0 unit 0 family inet filter input` |

### Rate limiting with a token bucket

A filter can only say yes or no. Some traffic has to be allowed from sources you can't list in advance (RFC 6192 §3.3 notes that discarding all ICMP would hurt tools such as ping and traceroute), so a flood of it would pass the filter. A **policer** caps it. It works like a bucket of tokens: the bucket refills at a fixed rate,
say 20 tokens a second, up to a maximum (the **burst**). Each packet takes one token. A packet that
finds the bucket empty is dropped.

| Packets arriving | Rate 20/s, burst 20 | Result |
|---|---|---|
| 5 a second (normal pings) | the bucket never empties | every packet passes |
| 200 a second for 3 s (a flood) | 20 in the bucket + 20 a second × 3 s | about 80 pass, about 520 dropped |

A policer doesn't know a good packet from a bad one. Everyone who shares a bucket shares the drops,
so this lab's policy gives each **class** of traffic its own bucket. Part 3 measures exactly that.
## Part 1 — What reaches the router itself

### The problem

`r1` has to talk to exactly two other routers: `isp` (BGP) and `r2` (OSPF). Its engineers log in
from one network, `192.168.10.0/24`. Yet right now anyone on the Internet can open a connection to
its SSH server or its BGP port and ping it as fast as they like. None of those connections has to
succeed to do harm. Each one makes `r1`'s processor do some work, and some of the things it works
on are small and shared.

### What r1 lets in today

`r1` is a Linux router: FRR's routing daemons and OpenSSH run as ordinary programs, and the Linux
kernel hands each of them the packets addressed to its port. Nothing stands in front of them yet.
Ask the kernel which programs are listening, and on which addresses:

```bash on:r1
ss -ltnp | grep -E ":22 |:179 "
```

```text
LISTEN 0      128          0.0.0.0:179        0.0.0.0:*    users:(("bgpd",pid=156,fd=22))
LISTEN 0      128          0.0.0.0:22         0.0.0.0:*    users:(("sshd",pid=95,fd=3))
LISTEN 0      128             [::]:179           [::]:*    users:(("bgpd",pid=156,fd=23))
LISTEN 0      128             [::]:22            [::]:*    users:(("sshd",pid=95,fd=4))
```

`0.0.0.0` means "every address of this router": the SSH server and the BGP daemon (`bgpd`) accept
connections on `r1`'s link to `isp` and on its loopback, from anyone. A port nobody listens on is
answered too: the kernel sends a Transmission Control Protocol (TCP) reset (RST), which tells a scanner the address is alive. So
today `r1` has neither half of an infrastructure ACL: nothing says *what* may come in, and nothing
says *from whom*.

| Traffic to r1 | Needed from | Today |
|---|---|---|
| TCP to port 22 (SSH: someone logging in to r1) | `192.168.10.0/24` | anyone |
| TCP to port 179 (BGP: a peer connecting to r1) | `10.0.1.1` (`isp`) | anyone |
| protocol 89 (OSPF) | `10.0.2.0/31` (the core link) | anyone |
| ICMP echo (ping) | anyone, within reason | anyone, without limit |
| anything else | nobody | answered with a reset |

### A small resource: logins in progress

An SSH server has to limit how many people may be *in the middle of* logging in. Until the password or key is checked, the server knows nothing about who is there, so it caps how many such connections it will hold. OpenSSH's `MaxStartups` sets the limit (its default is `10:30:100`:
start refusing 30 % of new connections at 10, all of them at 100). A connection holds its slot until
it logs in, leaves, or runs out of `LoginGraceTime` (default 120 seconds).

`r1`'s SSH server is set to `MaxStartups 20`, a hard limit of twenty logins in progress, which is
what SR Linux sets on its own SSH servers. So twenty silent TCP connections, a few kilobytes of
traffic, lock every engineer out of the router for as long as the attacker keeps them open. No
password is guessed and nothing is "hacked": the server is simply full.

```show
title: Twenty silent connections fill r1's login slots
text: Simulated. The attacker opens connections to r1's SSH port and says nothing; admin's login is turned away.
start:
  ports:
    r1:eth1: {text: "slots 0/20", tone: ok}
simulate:
  - caption: "The attacker opens a TCP connection to r1's port 22. r1's SSH server greets it and waits for a login that never comes."
    send:
      - {path: [attacker, isp, r1], label: "TCP SYN :22", color: "#c92a2a"}
    ports: {r1:eth1: {text: "slots 1/20", tone: warn}}
  - caption: "It does it again, twenty times in a second. Each silent connection keeps its slot for up to two minutes."
    send:
      - {path: [attacker, isp, r1], label: "×20 silent", color: "#c92a2a"}
    ports: {r1:eth1: {text: "slots 20/20", tone: bad}}
  - caption: "The engineer on admin tries to log in. r1 answers 'Not allowed at this time' and hangs up: the router is fine, but nobody can get to its command line."
    send:
      - {path: [admin, r2, r1], label: "SSH login", color: "#1c7ed6", drop: "Not allowed at this time"}
  - caption: "Everything else carries on. BGP, OSPF and srv's web traffic never notice; the damage is that the people who run the network are locked out of it."
    send:
      - {path: [attacker, isp, r1, r2, srv], label: "web (transit)", color: "#e8590c"}
```

**Predict.** The attacker runs `ssh-hold`, which opens 30 connections. What will `admin` see when it
connects in the next fifteen seconds, and why don't BGP and OSPF care?

Run **Attack: hold r1's SSH login slots** from **Tests**, then at once **admin logs in to r1 (SSH
greeting)**. Or by hand:

```bash on:attacker
ssh-hold 10.255.0.1 30 15
```

```bash on:admin
timeout 5 socat -T4 - TCP:10.255.0.1:22 </dev/null | head -c 40; echo
```

```text
ssh-hold: holding 20 silent connections to 10.255.0.1:22 for 15 s (70 turned away, 0 got no answer)
```

```text
Not allowed at this time
```

While the attack runs, look at it from r1's side. The SSH server writes its count of logins in
progress into its process title:

```bash on:r1
ps aux | grep "[s]shd.*listener"
```

```text
   95 root      0:00 sshd: /usr/sbin/sshd [listener] 20 of 20-20 startups
```

### What happened

Twenty of the attacker's connections got a greeting (`SSH-2.0-OpenSSH…`) and sat on it. The rest,
and admin's, got `Not allowed at this time` and a closed connection. Nothing was flooded: 30 TCP
connections are a few kilobytes. The attack works because the SSH server's slots are shared by
everyone, and nothing stops everyone from reaching them. After fifteen seconds `ssh-hold` closes its
connections, the slots free, and admin can log in again. A real attacker just doesn't stop.

`srv`'s web page, meanwhile, loads from the attacker as before (try **attacker fetches srv's web
page through r1**). That traffic goes *through* r1 and never reaches the SSH server. Keep that test
in mind: it must still work at the end of the lab.

```quiz
question: "Why can 20 silent TCP connections lock admin out, when they carry almost no traffic?"
choices:
  - text: "The SSH server allows only 20 logins in progress, and each silent connection holds one until its grace time runs out"
    correct: true
    why: "MaxStartups caps unauthenticated connections. The resource exhausted is slots, not bandwidth or CPU."
  - text: "The connections fill r1's eth1 link"
    why: "Thirty connections are a few kilobytes; the link is nowhere near full."
  - text: "They guess the admin password and change it"
    why: "ssh-hold never sends a byte after connecting; no login is attempted."
```

## Part 2 — An infrastructure ACL: who may talk to the router

### Allow by source, not just by port

The fix for Part 1 isn't a bigger SSH server: it's not letting strangers reach it. `r1`'s
engineers log in from `192.168.10.0/24`, so that's the only source SSH should accept. The same
reasoning covers everything else: BGP comes from one address, `isp`'s `10.0.1.1`; OSPF comes from
the core link, `10.0.2.0/31`. RFC 6192 §3.2 says it in one line: the filter should "explicitly
define 'allowed' traffic (including Internet Protocol (IP) addresses, protocols, and ports)".

On Linux the place for it is an nftables chain on the **input** hook. The nft manual: "Packets
delivered to the local system are processed by the input hook", while packets "forwarded to a
different host" go through the forward hook. A chain on the input hook therefore sees exactly
what a router's control-plane filter should see, and transit traffic never passes through it.

```show
title: The same attack against a filter that checks the source
text: Simulated. r1's input chain now accepts SSH only from the operations network; the attacker's connections are dropped.
start:
  ports:
    r1:eth1: {text: "22: NOC only", tone: ok}
simulate:
  - caption: "The attacker opens a connection to port 22. Its source, 198.51.100.10, isn't in 192.168.10.0/24, so the accept rule doesn't match; the drop rule after it does, before the SSH server sees it."
    send:
      - {path: [attacker, isp, r1], label: "TCP SYN :22", color: "#c92a2a", drop: "SSH: everyone else"}
  - caption: "No connection, no slot. The SSH server's count stays at zero however long the attacker tries."
    ports: {r1:eth1: {text: "slots 0/20", tone: ok}}
  - caption: "admin's login comes from 192.168.10.10, matches the accept rule and gets in."
    send:
      - {path: [admin, r2, r1], label: "SSH login", color: "#2b8a3e"}
  - caption: "Transit is untouched: the chain is on the input hook, which only sees packets addressed to r1."
    send:
      - {path: [attacker, isp, r1, r2, srv], label: "web (transit)", color: "#e8590c"}
```

**Predict.** After Task 1 the attacker's connections are dropped. What will `ssh-hold` report
when it can't even open a connection, and why does admin get in at once?

**Task 1.** Let only the operations network, `192.168.10.0/24`, reach r1's SSH server. In `r1`'s
Linux shell:

```bash on:r1
nft -f - <<'NFT'
table inet iacl {
  chain input {
    type filter hook input priority 0; policy accept;
    iif lo accept
    ct state established,related accept
    tcp dport 22 ip saddr 192.168.10.0/24 counter accept comment "SSH: operations network"
    tcp dport 22 counter drop comment "SSH: everyone else"
  }
}
NFT
```

```vendors
junos:
  cmd: |
    # a Junos filter ends with an implicit discard: a real one needs terms for BGP, OSPF and ICMP too
    set firewall family inet filter protect-RE term ssh-term from source-address 192.168.10.0/24
    set firewall family inet filter protect-RE term ssh-term from protocol tcp
    set firewall family inet filter protect-RE term ssh-term from destination-port ssh
    set firewall family inet filter protect-RE term ssh-term then accept
    set interfaces lo0 unit 0 family inet filter input protect-RE
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/routing-stateless-firewall-filter-security-accept-traffic-from-trusted-source-configuring.html
```

Read it top to bottom, first match wins, as in `services-acls`. `iif lo accept` keeps the router's
conversations with itself working. `ct state established,related accept` lets in packets of
connections that already exist (more on that below). Then the two SSH rules: the operations
network is accepted, everyone else dropped. The chain's policy is still `accept`, so nothing but
SSH has changed yet.

Wait until the last attack is over (fifteen seconds), then run it again, and admin's login
straight after.

```text
ssh-hold: holding 0 silent connections to 10.255.0.1:22 for 15 s (0 turned away, 3 got no answer)
```

```text
SSH-2.0-OpenSSH_10.0
```

"Got no answer" is what a drop looks like from outside: the connection attempt times out, and
`ssh-hold` gives up after three silent tries.

Why wait? Connections that already hold a slot when you add the rule stay in the SSH server until
their grace time runs out: the attacker's closing packets now match the drop rule, so the server
never hears them leave. A filter protects the slots from new connections; it can't empty them.

### The hole a stateless list leaves: source ports

A router whose filter is stateless (it remembers nothing between packets, like SR Linux's CPM
filter) needs a second SSH rule: one that lets in TCP *from* port 22, so that when the router
itself logs in somewhere, the replies get back. An attacker can use that rule by sending *from*
port 22, which looks exactly like a reply. Try it here:

```bash on:attacker
timeout 4 socat -T3 - TCP:10.255.0.1:22,sourceport=22,reuseaddr,connect-timeout=3 </dev/null | head -c 20; echo "(nothing: $?)"
```

```text
2026/12/18 07:51:21 socat[126] E connecting to AF=2 10.255.0.1:22: Operation timed out
(nothing: 0)
```

Nothing comes back. Your chain has no "from port 22" rule; it has `ct state
established,related accept`. Linux's connection tracking (conntrack, from `services-acls`)
remembers every connection `r1` itself opened, so a real reply is recognized as part of it, and a
packet that only *claims* to be a reply is a new connection like any other. Stateful filtering
closes the source-port hole by design.

> **Think about it:** `services-router-protection` builds this lab on SR Linux, whose CPM filter
> ships with exactly such "from port 22", "from port 53" and "from port 179" entries. What does a
> stateless router have to do instead?

### The routing protocols

**Task 2.** Turn the chain into a full infrastructure ACL: BGP only from `isp`, OSPF only from the
core link, ICMP from anyone (Part 3 limits it), and a **policy of drop** for everything else. The
`nft -f` file replaces the whole table, so delete the old one first:

```bash on:r1
nft delete table inet iacl
nft -f - <<'NFT'
table inet iacl {
  chain input {
    type filter hook input priority 0; policy drop;
    iif lo accept
    ct state established,related accept
    tcp dport 22 ip saddr 192.168.10.0/24 counter accept comment "SSH: operations network"
    tcp dport 179 ip saddr 10.0.1.1 counter accept comment "BGP: isp"
    ip protocol ospf ip saddr 10.0.2.0/31 counter accept comment "OSPF: core link"
    ip protocol icmp counter accept comment "ICMP: anyone"
    counter comment "drop all else"
  }
}
NFT
```

```vendors
junos:
  cmd: |
    set firewall family inet filter protect-RE term bgp-term from source-address 10.0.1.1/32
    set firewall family inet filter protect-RE term bgp-term from protocol tcp
    set firewall family inet filter protect-RE term bgp-term from destination-port bgp
    set firewall family inet filter protect-RE term bgp-term then accept
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/routing-stateless-firewall-filter-security-accept-traffic-from-trusted-source-configuring.html
```

The last rule has no match and no verdict: it only counts what reaches the end, which the policy
then drops. Now check that you haven't cut off your own neighbors, which is the classic way to
turn a security change into an outage:

```on:r1
show bgp summary
show ip ospf neighbor
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65002         7         7        4    0    0 00:01:33            1        4 isp

Neighbor ID     Pri State           Up Time         Dead Time Address         Interface
10.255.0.2        1 Full/-          1m23s             36.569s 10.0.2.1        eth2:10.0.2.0
```

And from the attacker, **attacker probes r1's BGP port**, and a port nobody listens on:

```bash on:attacker
timeout 5 socat -T3 /dev/null TCP:10.255.0.1:8080,connect-timeout=3
```

```text
TCP 179: no connection
```

```text
2026/12/18 07:51:32 socat[139] E connecting to AF=2 10.255.0.1:8080: Operation timed out
```

Before Task 2 the same probe of port 8080 printed `Connection refused`.

### What happened

Before Task 2, **attacker probes r1's BGP port** printed `TCP 179: connected`: r1's TCP stack
completed the handshake with a stranger, and BGP then had to work out it wasn't a configured peer.
That's work for the processor on every attempt, and it's the same door a forged TCP reset into a
live session would use, the threat `inet-session-hardening` covers.

Now the packet stops in the
input hook, and so does the probe of port 8080: before, the kernel answered it with a reset
("Connection refused"); now it gets silence ("timed out"), so the scanner no longer sees a reset from the router. The
counters show the filter working:

```bash on:r1
nft list chain inet iacl input
```

```text
table inet iacl {
	chain input {
		type filter hook input priority filter; policy drop;
		iif "lo" accept
		ct state established,related accept
		tcp dport 22 ip saddr 192.168.10.0/24 counter packets 0 bytes 0 accept comment "SSH: operations network"
		tcp dport 179 ip saddr 10.0.1.1 counter packets 0 bytes 0 accept comment "BGP: isp"
		ip protocol ospf ip saddr 10.0.2.0/31 counter packets 1 bytes 68 accept comment "OSPF: core link"
		ip protocol icmp counter packets 0 bytes 0 accept comment "ICMP: anyone"
		counter packets 6 bytes 360 comment "drop all else"
	}
}
```

The last line counted the attacker's six packets: each probe was a synchronize (SYN) packet and its
retries. The SSH and BGP rules show 0 because those sessions already existed: their packets are
accepted by the conntrack rule above them, as "established".

The BGP session with `isp` and the OSPF adjacency with `r2` stayed up, because their packets come
from exactly the addresses the rules name.

<details class="deeper"><summary>Going deeper: spoofed sources, and why the iACL starts with anti-spoofing</summary>

A source-address check can be fooled by a packet that *lies* about its source. An attacker on the
Internet can send a packet from `10.0.1.1`. For a TCP connection that doesn't get far (the replies
go to the real `isp`, so the handshake never completes), but a single User Datagram Protocol (UDP) packet or a forged TCP
reset needs no reply.

This is why Cisco's design puts anti-spoofing first: drop packets arriving
from the Internet that claim a source inside your own network. `inet-anti-spoofing-frr` builds that
with Best Current Practice (BCP) 38 filters and unicast Reverse Path Forwarding (uRPF);
`inet-session-hardening-frr` adds the time-to-live check, the Generalized TTL Security Mechanism
(GTSM), that makes a forged BGP packet from far away detectable.

</details>

```quiz
question: "Why did the attacker's connection from source port 22 get nothing back, even after Task 1 only?"
choices:
  - text: "The chain tracks connections: a packet from port 22 that isn't part of a connection r1 opened is a new SSH connection, and the drop rule catches it"
    correct: true
    why: "ct state established,related accepts real replies only. The attacker picks its own source port, but can't fake conntrack's memory."
  - text: "Linux refuses every packet whose source port is below 1024"
    why: "It doesn't: privileged ports limit which local program may bind, not what arrives from outside."
  - text: "The SSH server ignores clients that use port 22"
    why: "The packet never reached the SSH server; the input hook dropped it."
```

```quiz
question: "What does r1's input chain do to the attacker's web request to srv?"
choices:
  - text: "Nothing: it's transit traffic, which goes through the forward hook, not the input hook"
    correct: true
    why: "The input hook sees only packets delivered to the local system. The fourth part of an iACL, permit transit, is built in."
  - text: "Drops it with the chain's policy, since no rule accepts TCP port 80"
    why: "A packet for 192.168.2.10 is forwarded; it never enters the input chain."
```

## Part 3 — Policing what has to stay open

### Some traffic must be allowed from anywhere

Not everything can be narrowed to one source. Ping, traceroute's ICMP time-exceeded messages and path Maximum Transmission Unit (MTU) discovery's "fragmentation needed" messages can arrive from networks you can't list in advance, and RFC 6192 §3.3 warns that discarding all ICMP hurts ping and traceroute. RFC 6192 §3.1 keeps ICMP open and rate-limits it instead ("rate-limited to 500 kbps for each category" in its
example). Task 2 accepts ICMP from anyone, without a limit.

### r1, before

Measure what `r1` answers when the attacker sends 200 echo requests a second for three seconds:

```bash on:attacker
ping-burst 10.255.0.1 200 3
```

```text
ping-burst: sent 600 echo requests to 10.255.0.1 in 3 s (200/s), 600 replies came back
```

Every one answered: 600 packets the processor had to handle, and a real router's processor can
only handle so many before its routing protocols start missing hellos.

### A token bucket, and the classes in front of it

nftables' `limit` statement is the token bucket from Concepts. The nft manual: it "matches at a
limited rate using a token bucket filter". `limit rate 20/second burst 20 packets` matches while
tokens remain, and stops matching when the bucket is empty.

A single bucket for all echo requests would be fair, and wrong. The attacker's 200 a second would
use every token as it appears, and `mon`'s pings would find the bucket empty. (Tried while writing
this lab, with only the two limit rules: `10 packets transmitted, 0 received`, twice.) So the
policy gets a **class** for the operations network first, then the bucket for everyone else, then
a drop for what the bucket refuses.

```show
title: One bucket for strangers, a lane for the operators
text: Simulated. r1 polices echo requests from the Internet at 20 a second; the operations network has its own class.
start:
  ports:
    r1:eth1: {text: "bucket 20/20", tone: ok}
simulate:
  - caption: "The attacker sends 200 echo requests a second. The first 20 take the bucket's tokens and are answered."
    send:
      - {path: [attacker, isp, r1], label: "echo ×20", color: "#e8590c"}
    ports: {r1:eth1: {text: "bucket 0/20", tone: bad}}
  - caption: "The bucket refills at 20 tokens a second, so of every 200 that arrive, about 20 are answered and 180 dropped."
    send:
      - {path: [attacker, isp, r1], label: "echo ×180", color: "#c92a2a", drop: "over the limit"}
  - caption: "mon's ping arrives from 192.168.10.130. The first rule matches its source and accepts it: it never touches the strangers' bucket."
    send:
      - {path: [mon, r2, r1], label: "echo", color: "#1c7ed6"}
      - {path: [r1, r2, mon], label: "reply", color: "#c2255c", at: 1.4}
  - caption: "Without that first rule mon shares the empty bucket. Tried in this lab: all ten of mon's pings lost, twice."
    send:
      - {path: [mon, r2, r1], label: "echo", color: "#1c7ed6", drop: "bucket empty"}
```

There's one trap, and it's in your own Task 2. Connection tracking doesn't only follow TCP: it
pairs ICMP echo requests and replies by their identifier, so once `r1` has answered the first ping
of a stream, the next echo requests with the same identifier count as part of an "established"
flow. Placed below `ct state established,related accept`, a limit would only ever see the first
ping of each stream.

Tried while writing this lab, with the limit
below the conntrack rule: all 600 echo requests of a burst answered, and the limit rule's counter at
`packets 1`. The ping rules go above it.

**Predict.** With a bucket of 20 refilling at 20 a second, how many of the attacker's 600 echo
requests will `r1` answer, and how many of `mon`'s?

**Task 3.** Police echo requests addressed to `r1`: accept them from `192.168.10.0/24`, accept 20 a
second (burst 20) from everyone else, and drop the rest, above the conntrack rule. Other ICMP
(unreachables, time-exceeded) stays accepted.

```bash on:r1
nft delete table inet iacl
nft -f - <<'NFT'
table inet iacl {
  chain input {
    type filter hook input priority 0; policy drop;
    iif lo accept
    icmp type echo-request ip saddr 192.168.10.0/24 counter accept comment "ping: operations network"
    icmp type echo-request limit rate 20/second burst 20 packets counter accept comment "ping: everyone else, 20 a second"
    icmp type echo-request counter drop comment "ping: over the limit"
    ct state established,related accept
    tcp dport 22 ip saddr 192.168.10.0/24 counter accept comment "SSH: operations network"
    tcp dport 179 ip saddr 10.0.1.1 counter accept comment "BGP: isp"
    ip protocol ospf ip saddr 10.0.2.0/31 counter accept comment "OSPF: core link"
    ip protocol icmp counter accept comment "other ICMP: anyone"
    counter comment "drop all else"
  }
}
NFT
```

```vendors
ios-xe:
  cmd: |
    ! the guide's own example: one class (Telnet) policed in bits per second
    access-list 140 permit tcp any any eq telnet
    class-map telnet-class
     match access-group 140
    policy-map control-plane-in
     class telnet-class
      police 80000 conform transmit exceed drop
    control-plane
     service-policy input control-plane-in
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/qos_plcshp/configuration/xe-3s/qos-plcshp-ctrl-pln-plc.html
```

Run the burst again:

```bash on:attacker
ping-burst 10.255.0.1 200 3
```

```text
ping-burst: sent 600 echo requests to 10.255.0.1 in 3 s (200/s), 79 replies came back
```

Then run **Attack: ping flood at r1 in the background (8 s)** and, while it runs, **mon pings r1
while the Internet floods it**. Finally, read the counters:

```bash on:r1
nft list chain inet iacl input
```

```text
table inet iacl {
	chain input {
		type filter hook input priority filter; policy drop;
		iif "lo" accept
		icmp type echo-request ip saddr 192.168.10.0/24 counter packets 10 bytes 840 accept comment "ping: operations network"
		icmp type echo-request limit rate 20/second burst 20 packets counter packets 258 bytes 7224 accept comment "ping: everyone else, 20 a second"
		icmp type echo-request counter packets 1942 bytes 54376 drop comment "ping: over the limit"
		ct state established,related accept
		...
	}
}
```

`mon`'s ten pings all came back (`10 packets transmitted, 10 received`), and they are the 10 packets
on the first rule.

### What happened

The arithmetic from Concepts holds: 20 tokens in the bucket plus 20 a second for three seconds is
about 80 answers out of 600. The packets over the limit were dropped in the kernel's input hook,
before any program on `r1` had to handle them. `mon`'s pings matched the first rule and were all
answered, because the attacker never touched their class.

Notice what the policer did *not* do: it didn't tell the attacker's pings from anyone else's on the
Internet. A network engineer elsewhere pinging `r1` during the flood would also lose most of their
pings. That's the trade a policer makes: it keeps the processor's load bounded, and the class it
polices takes the loss. Choosing the classes (who gets a lane of their own, who shares a bucket) is
the real design work.

> **Think about it:** BGP from `isp` is allowed from exactly one address. Would you still police it?
> What would a forged flood "from" `10.0.1.1` do to the real session if you did, and if you didn't?

```quiz
question: "The attacker sends 200 echo requests a second for 3 seconds at a policer of 20 a second, burst 20. About how many are answered?"
choices:
  - text: "About 80: the 20 in the bucket, plus 20 for each second"
    correct: true
    why: "A token bucket passes its burst at once, then its rate. 20 + 20 × 3 ≈ 80."
  - text: "20: the burst, then nothing"
    why: "The bucket refills continuously at the rate; it isn't a one-off allowance."
  - text: "600: a policer only delays packets"
    why: "That's a shaper. A policer drops what finds the bucket empty."
```

```quiz
question: "Why do the ping rules sit above ct state established,related accept?"
choices:
  - text: "Conntrack treats a stream of pings as one flow, so later echo requests would be accepted as established and never reach the limit"
    correct: true
    why: "Conntrack pairs echo requests and replies by identifier. A rule below the conntrack rule only sees each stream's first packet."
  - text: "nftables reads rules from the bottom up"
    why: "It reads them top to bottom; that's exactly why the order matters."
  - text: "ICMP can't be tracked by conntrack, so it must come first"
    why: "It can, and that's the problem: echo requests become established."
```
## Implementation notes

- **Where Linux filters a router's own traffic.** An FRR router has no separate control-plane
  filter: the kernel delivers packets for the router's own addresses to its programs, and the
  nftables `input` hook is where they can be filtered and policed. Transit traffic takes the
  `forward` hook and never meets the chain. Docker's own `ip nat` table (from `iptables-nft`) shows
  up in `nft list ruleset`; leave it alone.
- **SR Linux.** `services-router-protection` builds this lab on SR Linux, whose default CPM filter
  (`acl acl-filter cpm`) already accepts by protocol and port and drops the rest, without sources.
  It's stateless, so it carries "from port 22" style entries that an attacker can use; the stateful
  chain here doesn't need them.
- **SSH slots.** `r1`'s `sshd` is configured with `MaxStartups 20` (`configs/r1-init.sh`), the value
  SR Linux 25.10 writes into its own SSH server configs, so both versions of the lab lock out at the
  same count. OpenSSH's own default, `10:30:100`, refuses at random from 10 and always at 100.
- **The refusal message.** The OpenSSH on `r1` (10.0p2 in `pyite/frr`, measured Dec 29 2026)
  turns a connection over the limit away with `Not allowed at this time`. SR Linux's SSH server
  (OpenSSH 9.2) and the OpenSSH 9.7 this lab's image carried before send `Exceeded MaxStartups`
  instead; both mean the slots are full.
- **Conntrack and ICMP.** Linux connection tracking can match an echo reply to its request by ICMP identifier ([conntrack(8)](https://www.netfilter.org/projects/conntrack-tools/conntrack-manpage.html)), so
  rule order decides whether a ping limit sees a whole stream or only its first packet (Task 3).

## Summary

- Most packets pass through a router. The few addressed to the router itself need its processor,
  which also runs the routing protocols and the logins.
- An attack on the router doesn't have to be big. You saw silent connections fill the SSH server's
  twenty login slots and shut the engineer out.
- An infrastructure ACL allows what the router needs, from whom it needs it, and drops everything
  else addressed to the router. Transit traffic must pass untouched.
- Allow by source as well as by port. You limited SSH, BGP and OSPF to the addresses they come
  from, then checked that the neighbors were still up.
- A stateless filter can't tell a reply from a packet that claims to be one. Your chain asks
  connection tracking, which closes that hole.
- What must stay open to everyone gets a policer. A bucket of 20 refilled at 20 a second let about
  80 of 600 pings through.
- A policer can't tell good packets from bad. Give the people who run the network a class of their
  own, so they don't share the drops.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Transit traffic | Packets that arrive on one interface and leave on another | Through the router, or to it |
| Punt | To hand a packet for the router itself to its general-purpose processor | The processor is the narrow part |
| Infrastructure ACL (iACL) | An ACL aimed at the network's own equipment | Infrastructure ACL: a filter for the router's own addresses |
| Receive filter | A filter in front of one router's processor, whatever interface a packet came in on | Infrastructure ACL: a filter for the router's own addresses |
| Policer | A limit on traffic that drops what exceeds it | Rate limiting with a token bucket |
| Token bucket | Tokens refill at a fixed rate up to a maximum, and each packet takes one | Rate limiting with a token bucket |
| Burst | The most tokens the bucket can hold | Rate limiting with a token bucket |
| Class | A kind of traffic that gets its own bucket | Rate limiting with a token bucket |

## Verify

```console
labctl check services-router-protection-frr
```

## Further consideration

1. Cisco's iACL guide puts the filter on the network's edge interfaces, matching the
   infrastructure address block as destination, instead of on each router's processor. What does
   each placement protect that the other doesn't, and why do large networks run both?
2. `r1`'s list names `192.168.10.0/24` in two entries today. When the operations network moves, how
   would you avoid hunting for every copy (nftables has named sets: `set noc { type ipv4_addr; flags interval; }`)?
3. The chain's policy drops silently. Would you log its drops? Cisco's guide warns that logging an entry hit
   often costs processor time itself: what would you do instead?
4. A policer protects the processor but not the class it polices. For BGP, which is better: a tight
   policer, the source filter alone, or the TCP authentication from `inet-session-hardening`?

## Reference

- D. Dugal, C. Pignataro and R. Dunn, [RFC 6192, Protecting the Router Control Plane](https://www.rfc-editor.org/rfc/rfc6192.html), March 2011: why the control plane must stay stable (§1), translating the examples to other vendors (§2); filtering traffic to the router by source, protocol and port (§3.2), rate-limiting ICMP (§3.1), the default policy and why dropping all ICMP hurts ping and traceroute (§3.3) (Introduction, Concepts, Parts 2 and 3)
- [Cisco, Protecting Your Core: Infrastructure Protection Access Control Lists](https://www.cisco.com/c/en/us/support/docs/ip/access-lists/43920-iacl.html): the four parts of an iACL, edge placement, the cost of logging (Concepts, Further consideration)
- [Cisco IOS-XE, Control Plane Policing](https://www.cisco.com/en/US/docs/ios-xml/ios/qos_plcshp/configuration/xe-3s/qos-plcshp-ctrl-pln-plc.html): `control-plane` and `service-policy input`; the forwarding plane applies the policy before punting to the route processor (Concepts, vendor tabs)
- [Junos, a filter that accepts only trusted sources to the Routing Engine](https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/example/routing-stateless-firewall-filter-security-accept-traffic-from-trusted-source-configuring.html): applying a filter to the input side of the Routing Engine (loopback) interface (Concepts, vendor tabs)
- [Nokia SR Linux 25.10, Access control lists](https://documentation.nokia.com/srlinux/25-10/books/acl-policy-based-routing/access-control-lists.html): the CPM filter, the stateless control-plane filter this lab's SR Linux version uses (Part 2)
- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): the input and forward hooks, `limit rate … burst`, counters (Part 3)
- [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): BGP listens on TCP port 179 (Part 1)
- [RFC 2328 Appendix A.1](https://www.rfc-editor.org/rfc/rfc2328.html): OSPF is IP protocol number 89 (Part 1)
- [OpenSSH sshd_config(5)](https://man.openbsd.org/sshd_config): `MaxStartups` (default 10:30:100) and `LoginGraceTime` (default 120 seconds) (Part 1)
