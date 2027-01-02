# Client connectivity troubleshooting

## Introduction

**What this lab is.** Every lab so far showed one job working: getting an address, finding a
neighbor, crossing a router, looking up a name. Real networks come to you the other way round, as a
user's complaint with no cause attached. This lab gives you helpdesk tickets and no instructions
for fixing them. You work from the symptom to the layer and the device where the packet stops,
with the method in "How to work a ticket" and the tools of this module.

**Where it came from.** The module's first lesson, `basics-primer`, ended with "When it breaks": a
short tour of how each of a host's jobs can fail. This lab is where you practice that, on a live
network.

**Where this lab fits.** This is the last lab of the module "How networks move data". It assumes
the labs listed below, and `basics-dns` comes just before it.

## Before you start

Finish these labs first. Every fault in this lab is one you've seen before. This lab assumes you can
use what each one taught:

<!-- only: srl -->
- `basics-ipv4-addressing`: addresses, masks, gateways
- `basics-ethernet-arp`: Ethernet and Address Resolution Protocol (ARP)
- `basics-ping-traceroute`: Internet Control Message Protocol (ICMP)
- `basics-dhcp`: Dynamic Host Configuration Protocol (DHCP) and relays
<!-- /only -->
<!-- only: frr -->
- `basics-ipv4-addressing-frr`: addresses, masks, gateways
- `basics-ethernet-arp-frr`: Ethernet and Address Resolution Protocol (ARP)
- `basics-ping-traceroute-frr`: Internet Control Message Protocol (ICMP)
- `basics-dhcp-frr`: Dynamic Host Configuration Protocol (DHCP) and relays
<!-- /only -->
- `basics-dns`: Domain Name System (DNS)

## Scenario

You're on the helpdesk for a small office. Local area network (LAN) A holds the office PCs, and the
server room holds the DHCP and DNS server (`srv`) and the intranet
<!-- only: srl -->
web server (`web`). Router `r1` connects the two. Four tickets are
waiting:
<!-- /only -->
<!-- only: frr -->
web server (`web`). Router `r1` connects the two, and a small box
on LAN A, `relay`, passes LAN A's DHCP requests to `srv`. Four tickets are waiting:
<!-- /only -->

1. **Ticket 1, a new starter on `pc1`:** "My new laptop says it has no network."
2. **Ticket 2, `pc2`:** "I can reach other PCs in the office, but nothing in the server room."
3. **Ticket 3, `pc3`:** "IT set this PC up by hand yesterday. It can't reach the server room."
4. **Ticket 4, everyone:** "The intranet, `http://intranet.pyite.lab/`, won't open. The web team
   says their server is up, at `192.168.20.80`."

You may not be able to see ticket 4 properly until some of the others are fixed. That's normal: one
fault often hides another.

| Node | Role | Addresses |
|---|---|---|
| `pc1` | new laptop, gets its address by DHCP | — |
| `pc2`, `pc3` | PCs set up by hand | `192.168.10.12`, `192.168.10.13`, gateway `192.168.10.1` |
| `sw1`, `sw2` | switches | — |
<!-- only: srl -->
| `r1` | router (SR Linux), also the DHCP relay for LAN A | e1-1 `192.168.10.1/24`; e1-2 `192.168.20.1/24` |
<!-- /only -->
<!-- only: frr -->
| `r1` | router (FRR) | eth1 `192.168.10.1/24`; eth2 `192.168.20.1/24` |
| `relay` | the DHCP relay for LAN A (dnsmasq in relay mode) | `192.168.10.2`; config in `/etc/dnsmasq.conf` |
<!-- /only -->
| `srv` | DHCP and DNS server (dnsmasq) | `192.168.20.5`; config in `/etc/dnsmasq.conf` |
| `web` | intranet web server | `192.168.20.80` |

The office uses `192.168.10.0/24` for LAN A and `192.168.20.0/24` for the server room. DHCP hands
out `.100`–`.150` on LAN A.

## Concepts for this lab

Troubleshooting is not guessing. You rule out layers in order, using live evidence. Each ticket in
this lab tests one of the client-connectivity mechanisms from this module. Your job is to move step
by step from the user's symptom to the exact layer and device where the packet stops. For the full
protocol background, read `basics-reading-addressing-arp` and `basics-reading-dhcp-dns`.

### A repeatable troubleshooting method

A user reports "the network is down", or "the website won't open". Three habits stop you wasting
time:

- **Isolate by layer,** bottom-up or by divide-and-conquer. Test from the link state up: addressing,
  then reachability on the local LAN, then routing off the subnet, and finally DNS and the
  application. Each test that passes rules out every layer below it.
- **Compare what you see with a known-good baseline.** Put the host's live addressing, routing
  table, neighbor cache and DNS answers side by side with what the network design expects. Don't
  assume a setting is right because someone configured it yesterday.
- **Change one thing at a time, and fix the root cause.** After each change, test again from the
  affected client. Repair the underlying service or configuration. A manual workaround on one
  workstation is not a fix.

### The five layers of client connectivity

To open an intranet web page by name, a host needs five layers of state, and all five must agree:

1. **Link and interface.** The Ethernet interface must be administratively `UP`, with `LOWER_UP`
   showing that a carrier is detected. That confirms Layer 1 and Layer 2 connectivity to the access
   switch.
2. **IPv4 address, prefix length and DHCP.** The host needs a valid Internet Protocol version 4
   (IPv4) address inside its LAN's subnet. It also needs the exact Classless Inter-Domain Routing
   (CIDR) prefix length that its neighbors and router use. Both are set either by hand or by
   **DHCP** (Request for Comments (RFC) 2131).

   Routers never forward `255.255.255.255` broadcasts (RFC 919 §7).
<!-- only: srl -->
   So a DHCP server on another subnet relies on a **DHCP relay agent** (RFC 1542) on the router. The relay listens on User
<!-- /only -->
<!-- only: frr -->
   So a DHCP server on another subnet relies on a **DHCP relay agent** (RFC 1542), which can run on a router or a host, here the `relay` box. The relay listens on User
<!-- /only -->
   Datagram Protocol (UDP) port 67, and stamps its client-facing interface address into `giaddr`. It
   forwards requests to the configured server (here as unicast, RFC 1542 §4.1.1), and passes the replies back to the client.
3. **Near or far, and ARP.** Before sending any IPv4 packet, the host compares the destination with
   its connected subnet route, using its prefix length (RFC 1122 §3.3.1).
   - A destination inside the connected prefix is local: the host sends an ARP Request (RFC 826) for
     the destination's own address.
   - A destination outside it falls through to the `default` route: the host sends an ARP Request for
     the **default gateway**.

   So *which address* appears in an ARP capture tells you at
   once whether the host thinks a destination is near or far. It also shows whether the target
   replied.
4. **End-to-end routing and reachability.** `ping` and `traceroute` check Layer 3 forwarding in both
   directions, by raw IP address. They skip name resolution completely. Test the local gateway, then
   a remote server's address: that separates a problem on the local LAN from a routing problem off
   the subnet.
5. **DNS and the application.** The stub resolver (`/etc/resolv.conf`) sends a query on UDP port 53
   to its DNS server (RFC 1035 §4.2), to turn the host name into an `A` record. Compare a web request by
   name (`curl http://<name>/`) with the same request by address (`curl http://<ip>/`), and read the
   raw `dig <name>` answer. Together they separate name resolution from the web server itself.

### Reading the diagnostic tools

Each command in this lab shows one layer of state:

| Command | What it shows | What to read in it |
|---|---|---|
| `ip -br addr show eth1` | the interface name, its operational state (`UP`), and its IPv4 address with the CIDR prefix length | no `inet` address means the interface has neither a static address nor an active DHCP lease |
| `ip route` | the connected subnet route the kernel installed (`proto kernel scope link`), and the `default via <gateway> dev eth1` route used for all off-subnet traffic | which gateway off-subnet traffic goes to |
| `ip neigh` | the Linux ARP cache, with each entry's Neighbor Unreachability Detection (NUD) state | `REACHABLE` or `STALE`: a Layer 2 reply was received. `INCOMPLETE` or `FAILED`: ARP requests went unanswered |
<!-- only: srl -->
| `info from state interface ethernet-1/1 subinterface 0 ipv4 dhcp-relay` (on `r1`) | the relay's operational state, its configured server list, its `gi-address`, and six packet counters: received, relayed and discarded, once for packets from clients (`client-packets-…`) and once for packets from servers (`server-packets-…`) | compare `r1`'s counters with `/var/log/dnsmasq.log` on `srv`: together they show whether packets are reaching the relay, leaving it, arriving at the server, or coming back |
<!-- /only -->
<!-- only: frr -->
| `/var/log/dnsmasq.log` and `/etc/dnsmasq.conf` (on `relay`) | the configuration's `dhcp-relay=<giaddr>,<server>` line says which address the relay stamps into `giaddr`, and where it sends requests. The log has a `DHCP relay from <giaddr> to <server>` line when the relay starts, and a `DHCP relay at <giaddr> -> <server>` line for each message it passes on | compare the relay's log with `/var/log/dnsmasq.log` on `srv`, and capture on the `r1`–`sw2` link: together they show whether packets are reaching the relay, leaving it, arriving at the server, or coming back |
<!-- /only -->
| `dig <name>` | the `status:` (`NOERROR`, `NXDOMAIN`, `SERVFAIL`, or a timeout), the `SERVER:` line, and the `ANSWER SECTION` record | the `SERVER:` line confirms which resolver answered |
| `curl` | whether the web request worked | a timeout or connection error by name, together with a working response by address, puts the issue in DNS |

<details class="deeper"><summary>Going deeper: choosing a method</summary>

Cisco's troubleshooting course lists these methods ([Ranjbar, InformIT](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=3)).
Every method has the same aim: cut the number of places the fault could be, as fast as possible.
The "Fits when" column is this lab's own guidance, not Cisco's.

| Method | How it works | Fits when |
|---|---|---|
| Bottom-up | check link, then addressing, then routing, then names and the application | the symptom is vague ("no network") |
| Top-down | start at the application and work down | the symptom names an application, and lower layers are probably fine |
| Divide and conquer | start in the middle, often with a `ping` by address, and go up or down depending on the result | you want to halve the search with each test |
| Follow the path | test or capture hop by hop from the source toward the destination | traffic crosses several devices |
| Compare with a working case | put a failing host's output beside a working one's and look for differences | a similar host works |

Before any test, two questions narrow things down. **Scope:** is it one user, one LAN or everyone?
A fault that hits one PC points first at that PC or its port; one that hits everyone points first at a
shared service or device. **Change:** what changed recently? A recent change is a quick lead, and
"nothing changed" is worth checking rather than believing.

</details>

<details class="deeper"><summary>Going deeper: where to capture, and what a capture proves</summary>

A capture shows what crossed one point, and nothing about anywhere else. Its value comes from
where you put it:

- **Two points bracket a fault.** If a request shows up on the link entering a device but not on the
  link leaving it, the problem is in that device. If it leaves and nothing comes back, look further
  along, or at the return path.
- **A request with no reply** says the request got that far. Whether the destination never got it,
  or its reply took another route, needs a capture nearer the destination.
- **Broadcast versus unicast** matters. A switch floods broadcasts everywhere but sends unicast only
  toward the destination's port, so a capture on a third host's link sees only part of a
  conversation.
- **A host's own capture** sees packets as that host's network stack sees them, which is close to
  the wire but not the wire itself.

Real networks rarely let you capture on every cable. Switches can copy a port's traffic to another
port for capture (port mirroring), and routers and servers can capture on their own interfaces, so
plan where the evidence will come from before you need it.

</details>

<details class="deeper"><summary>Going deeper: closing a ticket well</summary>

A fix isn't finished until someone else can understand it. A good ticket note answers six questions:

1. **Symptom:** what the user saw, in their words.
2. **Scope:** who and what was affected.
3. **Evidence:** the outputs that showed where the fault was, before the fix.
4. **Cause:** the setting or failure itself, on which device.
5. **Fix and check:** what you changed, and the same test passing afterwards.
6. **Prevention:** what stops it happening again, such as a template, a monitor or a review step.

Keep the before and after outputs. They prove the fix, and the next engineer who meets the same
symptom can match it to your note in seconds.

</details>

## How to work a ticket

Start where the user is, and work up the layers. Each question rules something out:

```mermaid
flowchart TD
  A["Does the PC have an address<br/>in the right subnet?"] -->|no| A1["DHCP or manual<br/>addressing"]
  A -->|yes| B["Can it reach its<br/>own gateway?"]
  B -->|no| B1["link, ARP or<br/>gateway setting"]
  B -->|yes| C["Can it reach the<br/>server by address?"]
  C -->|no| C1["mask, gateway or<br/>routing beyond it"]
  C -->|yes| D["Does the name give<br/>the right address?"]
  D -->|no| D1["DNS"]
```

| Question | On the PC | Elsewhere |
|---|---|---|
| Address and mask? | `ip -br addr show eth1` | the DHCP server's log |
| Gateway and ARP? | `ip route`, `ip neigh` | ARP in a capture on the PC's link |
| Reach the server by address? | `ping 192.168.20.80`, `traceroute -n` | — |
| Name to address? | `dig intranet.pyite.lab` | `/etc/dnsmasq.conf` on `srv` |
<!-- only: srl -->
| Did DHCP get relayed? | `udhcpc -i eth1 -n -q` | `info from state interface ethernet-1/1 subinterface 0 ipv4 dhcp-relay` on `r1` |
<!-- /only -->
<!-- only: frr -->
| Did DHCP get relayed? | `udhcpc -i eth1 -n -q` | `/var/log/dnsmasq.log` on `relay`, a capture on the `r1`–`sw2` link |
<!-- /only -->

### What healthy output looks like

You can only spot a bad answer if you know what a good one looks like. Here is a healthy PC on a
different network, `10.5.1.0/24` with its gateway at `.1`:

```text
$ ip -br addr show eth1
eth1   UP   10.5.1.23/24            ← an address, and the same prefix length as the rest of the LAN

$ ip route
default via 10.5.1.1 dev eth1      ← the gateway: an address inside 10.5.1.0/24
10.5.1.0/24 dev eth1 ...           ← "the whole subnet is right here"

$ ip neigh
10.5.1.1 dev eth1 lladdr 3a:11:9c:00:00:01 REACHABLE   ← the gateway answered ARP
```

And the signs of trouble:

| You see | It means |
|---|---|
| no `inet` address, or one starting `169.254.` | the PC never got an address (169.254/16 is the IPv4 link-local range, RFC 3927): look at DHCP |
<!-- only: srl -->
| a prefix length different from its neighbors' | the PC's idea of "near" is wrong (`basics-ipv4-addressing`, Part 3) |
<!-- /only -->
<!-- only: frr -->
| a prefix length different from its neighbors' | the PC's idea of "near" is wrong (`basics-ipv4-addressing-frr`, Part 3) |
<!-- /only -->
| `ip neigh` shows `INCOMPLETE` or `FAILED` | an ARP question got no answer: wrong address, or the device is unreachable |
| ARP requests for a far address | the mask is too short, so the PC thinks a far host is near |
| `dig` says `status: NXDOMAIN` | the name doesn't exist on the DNS server |
| `dig` says `NOERROR`, but with the wrong address | DNS is answering, with a wrong record |
| `dig` says `communications error to … timed out`, then `no servers could be reached` | the PC can't reach its DNS server at all |

Change one thing at a time, then test again from the user's PC. Fix the cause, not the symptom: a
user's PC with a hand-typed address isn't a fix for broken DHCP.

## Part 1 — Ticket 1: the new laptop

<!-- only: srl -->
```mermaid
flowchart LR
  P["pc1"] -->|broadcast| S1["sw1"] --> R["r1 (relay)"] -->|unicast| S2["sw2"] --> D["srv"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  P["pc1"] -->|broadcast| S1["sw1"] --> RL["relay"] -->|unicast| R["r1"] --> S2["sw2"] --> D["srv"]
```
<!-- /only -->

```bash on:pc1
udhcpc -i eth1 -n -q
ip -br addr show eth1
```

<!-- only: srl -->
```on:r1
info from state interface ethernet-1/1 subinterface 0 ipv4 dhcp-relay
```

```vendors
junos:
  cmd: show dhcp relay statistics
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-dhcp-relay-statistics.html
sros:
  cmd: show router dhcp statistics
  doc: https://documentation.nokia.com/sr/25-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-s-commands-sr-a-3.html#ai9j784myr
```
<!-- /only -->
<!-- only: frr -->
```bash on:relay
tail -n 20 /var/log/dnsmasq.log
cat /etc/dnsmasq.conf
```
<!-- /only -->

Check `srv`'s log too (**The DHCP and DNS server's log** in **Tests**).

<!-- only: srl -->
```show
title: A healthy relayed DHCP exchange, and where each hop leaves evidence
text: Step through a lease that works, and fill in the place each hop can be read. Then compare Ticket 1's evidence with it, row by row.
simplifies: Only DISCOVER and OFFER are drawn; REQUEST and ACK take the same two legs and move the same counters. srv's ping check before it offers is left out.
tables:
  "evidence along the chain":
    columns: [evidence, read it on, healthy sign]
    rows: []
simulate:
  - caption: "pc1 has no address yet, so it broadcasts a DHCP (Dynamic Host Configuration Protocol) DISCOVER from 0.0.0.0 port 68 to 255.255.255.255 port 67. sw1 floods it, and r1 hears it on e1-1."
    send:
      - path: [pc1, sw1, r1]
        label: "DISCOVER (broadcast)"
        color: "#1c7ed6"
        pdu: {proto: DHCP DISCOVER, Source IP: 0.0.0.0, Destination IP: 255.255.255.255, Source port: 68, Destination port: 67, "Relay (giaddr)": 0.0.0.0}
        tag: [Destination IP, "Relay (giaddr)"]
    tables: {"evidence along the chain": {set: [[client-packets-received, "r1: dhcp-relay state", rises]]}}
  - caption: "Broadcasts stop at a router, so r1 relays it: it writes its LAN A address, 192.168.10.1, into giaddr and sends the DISCOVER on as a unicast toward the DHCP server, out of e1-2."
    send:
      - path: [r1, sw2, srv]
        label: "DISCOVER (unicast · giaddr .10.1)"
        color: "#1c7ed6"
        pdu: {proto: DHCP DISCOVER (relayed), Source IP: 192.168.10.1, Destination port: 67, "Relay (giaddr)": 192.168.10.1}
        new: [Source IP, "Relay (giaddr)"]
        tag: ["Relay (giaddr)"]
    tables: {"evidence along the chain": {set: [[client-packets-relayed, "r1: dhcp-relay state", rises with received]]}}
  - caption: "srv reads giaddr 192.168.10.1, so it offers from LAN A's pool, .100–.150, with router 192.168.10.1 and a 10-minute lease. It sends the OFFER back to the relay's address, not to pc1."
    send:
      - path: [srv, sw2, r1]
        label: "OFFER (unicast to .10.1)"
        color: "#2b8a3e"
        pdu: {proto: DHCP OFFER, Source IP: 192.168.20.5, Destination IP: 192.168.10.1, "Your IP (yiaddr)": "from .100–.150", "Router (opt 3)": 192.168.10.1, "Lease (opt 51)": 600 s}
        tag: ["Your IP (yiaddr)", "Router (opt 3)"]
    tables: {"evidence along the chain": {set: [[srv's log, "srv: /var/log/dnsmasq.log", "DHCPDISCOVER, then DHCPOFFER"]]}}
  - caption: "r1 takes the OFFER in on e1-2 and passes it onto LAN A for pc1. REQUEST and ACK then follow the same two legs."
    send:
      - path: [r1, sw1, pc1]
        label: OFFER
        color: "#2b8a3e"
        pdu: {proto: DHCP OFFER, Source IP: 192.168.10.1, "Your IP (yiaddr)": "from .100–.150", "Router (opt 3)": 192.168.10.1, "Lease (opt 51)": 600 s}
        new: [Source IP]
        tag: ["Your IP (yiaddr)"]
    tables: {"evidence along the chain": {set: [["server-packets-received, -relayed", "r1: dhcp-relay state", both rise]]}}
  - caption: "After the ACK, pc1 configures the address, the /24 mask and the default route. udhcpc prints the lease instead of timing out."
    ports: {pc1:eth1: {text: has a lease, tone: ok}}
    tables: {"evidence along the chain": {set: [[pc1's address, "pc1: ip -br addr show eth1", "an address in .100–.150/24"]]}}
  - caption: "Reading it: a healthy chain moves every row, in this order. On a broken one, find the first row that stays still: the fault sits between that point and the last one that moved."
```
<!-- /only -->
<!-- only: frr -->
```show
title: A healthy relayed DHCP exchange, and where each hop leaves evidence
text: Step through a lease that works, and fill in the place each hop can be read. Then compare Ticket 1's evidence with it, row by row.
simplifies: Only DISCOVER and OFFER are drawn; REQUEST and ACK take the same two legs. srv's ping check before it offers is left out.
tables:
  "evidence along the chain":
    columns: [evidence, read it on, healthy sign]
    rows: []
simulate:
  - caption: "pc1 has no address yet, so it broadcasts a DHCP (Dynamic Host Configuration Protocol) DISCOVER from 0.0.0.0 port 68 to 255.255.255.255 port 67. sw1 floods it to every port, so relay hears it."
    send:
      - path: [pc1, sw1, relay]
        label: "DISCOVER (broadcast)"
        color: "#1c7ed6"
        pdu: {proto: DHCP DISCOVER, Source IP: 0.0.0.0, Destination IP: 255.255.255.255, Source port: 68, Destination port: 67, "Relay (giaddr)": 0.0.0.0}
        tag: [Destination IP, "Relay (giaddr)"]
  - caption: "Broadcasts stop at a router, so relay passes it on: it writes its own address, 192.168.10.2, into giaddr and sends the DISCOVER as a unicast toward the DHCP server, through its gateway r1."
    send:
      - path: [relay, sw1, r1, sw2, srv]
        label: "DISCOVER (unicast · giaddr .10.2)"
        color: "#1c7ed6"
        pdu: {proto: DHCP DISCOVER (relayed), Source IP: 192.168.10.2, Destination port: 67, "Relay (giaddr)": 192.168.10.2}
        new: [Source IP, "Relay (giaddr)"]
        tag: ["Relay (giaddr)"]
    tables: {"evidence along the chain": {set: [[relay's log, "relay: /var/log/dnsmasq.log", "a 'DHCP relay at' line per message"], [the unicast leg, "Capture on r1–sw2", "the DISCOVER, giaddr 192.168.10.2"]]}}
  - caption: "srv reads giaddr 192.168.10.2, a LAN A address, so it offers from LAN A's pool, .100–.150, with router 192.168.10.1 and a 10-minute lease. It sends the OFFER back to the relay's address, not to pc1."
    send:
      - path: [srv, sw2, r1, sw1, relay]
        label: "OFFER (unicast to .10.2)"
        color: "#2b8a3e"
        pdu: {proto: DHCP OFFER, Source IP: 192.168.20.5, Destination IP: 192.168.10.2, "Your IP (yiaddr)": "from .100–.150", "Router (opt 3)": 192.168.10.1, "Lease (opt 51)": 600 s}
        tag: ["Your IP (yiaddr)", "Router (opt 3)"]
    tables: {"evidence along the chain": {set: [[srv's log, "srv: /var/log/dnsmasq.log", "DHCPDISCOVER, then DHCPOFFER"]]}}
  - caption: "relay passes the OFFER onto LAN A for pc1. REQUEST and ACK then follow the same two legs."
    send:
      - path: [relay, sw1, pc1]
        label: OFFER
        color: "#2b8a3e"
        pdu: {proto: DHCP OFFER, Source IP: 192.168.10.2, "Your IP (yiaddr)": "from .100–.150", "Router (opt 3)": 192.168.10.1, "Lease (opt 51)": 600 s}
        new: [Source IP]
        tag: ["Your IP (yiaddr)"]
  - caption: "After the ACK, pc1 configures the address, the /24 mask and the default route. udhcpc prints the lease instead of timing out."
    ports: {pc1:eth1: {text: has a lease, tone: ok}}
    tables: {"evidence along the chain": {set: [[pc1's address, "pc1: ip -br addr show eth1", "an address in .100–.150/24"]]}}
  - caption: "Reading it: a healthy chain fills every row, in this order. On a broken one, find the first row that stays empty: the fault sits between that point and the last one that showed the exchange."
```
<!-- /only -->

<!-- only: srl -->
**Predict:** `pc1` has no address. Comparing `pc1`, `r1`'s relay state and counters, and `srv`'s
<!-- /only -->
<!-- only: frr -->
**Predict:** `pc1` has no address. Comparing `pc1`, `relay`'s log and configuration, and `srv`'s
<!-- /only -->
log, which hop in the chain above is the first one where the exchange breaks?

**Task 1.** Get `pc1` a DHCP lease on LAN A.

## Part 2 — Ticket 2: `pc2`

```mermaid
flowchart TD
  A["Check pc2: ip -br addr, ip route, ip neigh"] --> B{"Address, mask and<br/>default route match LAN A?"}
  B -->|no| C["Fix host IP setting"]
  B -->|yes| D["Capture ARP while pinging<br/>192.168.20.80"]
```

```bash on:pc2
ping -c2 192.168.10.1
ping -c2 192.168.20.80
ip -br addr show eth1
ip route
ip neigh
```

<!-- only: srl -->
```show
title: "Near or far: what pc2 decides before it sends"
text: Step through two healthy pings from pc2, one to an office PC and one to the server room, and see which route and which ARP question each one uses.
simplifies: Link-local addresses, ARP cache timers and the ICMP reply's own ARP lookups are left out.
tables:
  "pc2: route lookup":
    columns: [destination, route that matches, ARP asks for]
    rows: []
simulate:
  - caption: "pc2 pings pc3, 192.168.10.13. That is inside pc2's own 192.168.10.0/24, so the connected route matches: near. pc2 broadcasts an ARP (Address Resolution Protocol) request for pc3's own address."
    send:
      - path: [pc2, sw1, pc3]
        label: "ARP who-has .10.13"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Sender IP: 192.168.10.12, Target IP: 192.168.10.13, Destination MAC: broadcast}
        tag: [Target IP]
    tables: {"pc2: route lookup": {set: [[192.168.10.13, "192.168.10.0/24 (connected)", "pc3 itself"]]}}
  - caption: "pc3 answers with its MAC, and the ping goes straight across sw1. No router is involved, so a working ping to an office PC says nothing about the gateway."
    send:
      - {path: [pc3, sw1, pc2], label: "ARP is-at", color: "#2b8a3e"}
      - {path: [pc2, sw1, pc3], label: ICMP echo request, color: "#e8590c", at: 1.0}
      - {path: [pc3, sw1, pc2], label: ICMP echo reply, color: "#c2255c", at: 2.0}
  - caption: "pc2 pings web, 192.168.20.80. That is outside 192.168.10.0/24, so only the default route matches: far. pc2 asks ARP for its default gateway's address, never for web's."
    send:
      - path: [pc2, sw1, r1]
        label: "ARP who-has gateway"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Sender IP: 192.168.10.12, Target IP: the default gateway, Destination MAC: broadcast}
        tag: [Target IP]
    tables: {"pc2: route lookup": {set: [[192.168.20.80, default via the gateway, the gateway]]}}
  - caption: "On a healthy LAN the gateway is r1, and r1 answers from e1-1. pc2's ip neigh now shows the gateway REACHABLE."
    send: [{path: [r1, sw1, pc2], label: "ARP is-at (r1)", color: "#2b8a3e"}]
    ports: {pc2:eth1: {text: gateway known, tone: ok}}
  - caption: "pc2 sends the echo request to 192.168.20.80 inside a frame addressed to r1's MAC. r1 routes it out of e1-2 to web, and the reply comes back the same way."
    send:
      - path: [pc2, sw1, r1, sw2, web]
        label: ICMP echo request
        color: "#e8590c"
        pdu: {proto: ICMP echo request, Source IP: 192.168.10.12, Destination IP: 192.168.20.80, Destination MAC: r1 e1-1's MAC}
        tag: [Destination IP, Destination MAC]
      - {path: [web, sw2, r1, sw1, pc2], label: ICMP echo reply, color: "#c2255c", at: 2.6}
  - caption: "So far traffic needs three things to agree: the address and prefix in ip -br addr, the default route in ip route, and an ip neigh entry for that next hop that is REACHABLE. Read all three on the user's PC."
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Near or far: what pc2 decides before it sends"
text: Step through two healthy pings from pc2, one to an office PC and one to the server room, and see which route and which ARP question each one uses.
simplifies: Link-local addresses, ARP cache timers and the ICMP reply's own ARP lookups are left out.
tables:
  "pc2: route lookup":
    columns: [destination, route that matches, ARP asks for]
    rows: []
simulate:
  - caption: "pc2 pings pc3, 192.168.10.13. That is inside pc2's own 192.168.10.0/24, so the connected route matches: near. pc2 broadcasts an ARP (Address Resolution Protocol) request for pc3's own address."
    send:
      - path: [pc2, sw1, pc3]
        label: "ARP who-has .10.13"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Sender IP: 192.168.10.12, Target IP: 192.168.10.13, Destination MAC: broadcast}
        tag: [Target IP]
    tables: {"pc2: route lookup": {set: [[192.168.10.13, "192.168.10.0/24 (connected)", "pc3 itself"]]}}
  - caption: "pc3 answers with its MAC, and the ping goes straight across sw1. No router is involved, so a working ping to an office PC says nothing about the gateway."
    send:
      - {path: [pc3, sw1, pc2], label: "ARP is-at", color: "#2b8a3e"}
      - {path: [pc2, sw1, pc3], label: ICMP echo request, color: "#e8590c", at: 1.0}
      - {path: [pc3, sw1, pc2], label: ICMP echo reply, color: "#c2255c", at: 2.0}
  - caption: "pc2 pings web, 192.168.20.80. That is outside 192.168.10.0/24, so only the default route matches: far. pc2 asks ARP for its default gateway's address, never for web's."
    send:
      - path: [pc2, sw1, r1]
        label: "ARP who-has gateway"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Sender IP: 192.168.10.12, Target IP: the default gateway, Destination MAC: broadcast}
        tag: [Target IP]
    tables: {"pc2: route lookup": {set: [[192.168.20.80, default via the gateway, the gateway]]}}
  - caption: "On a healthy LAN the gateway is r1, and r1 answers from eth1. pc2's ip neigh now shows the gateway REACHABLE."
    send: [{path: [r1, sw1, pc2], label: "ARP is-at (r1)", color: "#2b8a3e"}]
    ports: {pc2:eth1: {text: gateway known, tone: ok}}
  - caption: "pc2 sends the echo request to 192.168.20.80 inside a frame addressed to r1's MAC. r1 routes it out of eth2 to web, and the reply comes back the same way."
    send:
      - path: [pc2, sw1, r1, sw2, web]
        label: ICMP echo request
        color: "#e8590c"
        pdu: {proto: ICMP echo request, Source IP: 192.168.10.12, Destination IP: 192.168.20.80, Destination MAC: r1 eth1's MAC}
        tag: [Destination IP, Destination MAC]
      - {path: [web, sw2, r1, sw1, pc2], label: ICMP echo reply, color: "#c2255c", at: 2.6}
  - caption: "So far traffic needs three things to agree: the address and prefix in ip -br addr, the default route in ip route, and an ip neigh entry for that next hop that is REACHABLE. Read all three on the user's PC."
```
<!-- /only -->

**Predict:** `pc2` reaches other office PCs. What does that tell you about its local LAN
connectivity, and which settings in `ip -br addr`, `ip route` and `ip neigh` must agree for remote
traffic to leave LAN A?

**Task 2.** Make `pc2` reach the server room.

## Part 3 — Ticket 3: `pc3`

```mermaid
flowchart TD
  A["Check pc3: ip -br addr, ip route, ip neigh"] --> B["Capture ARP on pc3–sw1<br/>while pinging 192.168.20.80"]
  B --> C["Compare observed ARP target<br/>against expected next hop"]
```

```bash on:pc3
ping -c2 192.168.20.80
ip -br addr show eth1
ip route
ip neigh
```

Capture `arp` on the `pc3`–`sw1` link while `pc3` pings `192.168.20.80`.

<!-- only: srl -->
```show
title: Reading an ARP capture on a PC's link
text: "Simulated: what a capture on pc3–sw1 shows for a healthy ping to the server room. Live: run pc3's ping, and watch who pc3 asks for."
simplifies: "Values from a healthy run (all four fixes applied, tcpdump on pc3 eth1). Only the first exchange is drawn; ping 2 sent no ARP."
live: {link: "pc3:eth1", filter: arp, label: ARP, color: "#1c7ed6"}
tables:
  "what each frame tells you":
    columns: [frame, field to read, it tells you]
    rows: []
simulate:
  - caption: "pc3 pings 192.168.20.80. Before any IP packet leaves, pc3 broadcasts an ARP request. Its target IP is the one thing to read: it is the address pc3 has decided is on its own LAN."
    send:
      - path: [pc3, sw1, r1]
        label: "ARP who-has ?"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Sender IP: 192.168.10.13, Target IP: the next hop pc3 chose, Destination MAC: broadcast}
        tag: [Target IP]
    tables: {"what each frame tells you": {set: [[ARP request, Target IP, "the next hop pc3 chose"]]}}
  - caption: "For a server in another subnet, a healthy host's next hop is its default gateway, so the target is the gateway's address and r1 answers from e1-1."
    send: [{path: [r1, sw1, pc3], label: "ARP is-at (r1)", color: "#2b8a3e", pdu: {proto: ARP reply, Sender IP: 192.168.10.1, Sender MAC: "1a:1d:03:ff:00:01"}, tag: [Sender MAC]}]
    tables: {"what each frame tells you": {set: [[ARP reply, Sender MAC, "who answered: here r1, 8 ms later"]]}}
  - caption: "Now the echo request leaves: IP destination 192.168.20.80, but the frame's destination MAC is r1's. Different IP and MAC destinations are the sign of a packet handed to a router."
    send:
      - path: [pc3, sw1, r1, sw2, web]
        label: ICMP echo request
        color: "#e8590c"
        pdu: {proto: ICMP echo request, Source IP: 192.168.10.13, Destination IP: 192.168.20.80, Destination MAC: "1a:1d:03:ff:00:01 (r1)"}
        tag: [Destination IP, Destination MAC]
      - {path: [web, sw2, r1, sw1, pc3], label: ICMP echo reply, color: "#c2255c", at: 2.6}
    tables: {"what each frame tells you": {set: [[ICMP echo, IP vs MAC destination, "routed (they differ) or local (they match)"]]}}
  - caption: "If a request gets no reply, the capture shows the who-has repeated with nothing coming back, and ip neigh shows that address INCOMPLETE or FAILED. Compare the target with the next hop the design expects."
```
<!-- /only -->
<!-- only: frr -->
```show
title: Reading an ARP capture on a PC's link
text: "Simulated: what a capture on pc3–sw1 shows for a healthy ping to the server room. Live: run pc3's ping, and watch who pc3 asks for."
simplifies: Only the first exchange is drawn; later pings reuse the ARP cache and send no new request.
live: {link: "pc3:eth1", filter: arp, label: ARP, color: "#1c7ed6"}
tables:
  "what each frame tells you":
    columns: [frame, field to read, it tells you]
    rows: []
simulate:
  - caption: "pc3 pings 192.168.20.80. Before any IP packet leaves, pc3 broadcasts an ARP request. Its target IP is the one thing to read: it is the address pc3 has decided is on its own LAN."
    send:
      - path: [pc3, sw1, r1]
        label: "ARP who-has ?"
        color: "#1c7ed6"
        pdu: {proto: ARP request, Sender IP: 192.168.10.13, Target IP: the next hop pc3 chose, Destination MAC: broadcast}
        tag: [Target IP]
    tables: {"what each frame tells you": {set: [[ARP request, Target IP, "the next hop pc3 chose"]]}}
  - caption: "For a server in another subnet, a healthy host's next hop is its default gateway, so the target is the gateway's address and r1 answers from eth1."
    send: [{path: [r1, sw1, pc3], label: "ARP is-at (r1)", color: "#2b8a3e"}]
    tables: {"what each frame tells you": {set: [[ARP reply, Sender MAC, "who answered for that address"]]}}
  - caption: "Now the echo request leaves: IP destination 192.168.20.80, but the frame's destination MAC is r1's. Different IP and MAC destinations are the sign of a packet handed to a router."
    send:
      - path: [pc3, sw1, r1, sw2, web]
        label: ICMP echo request
        color: "#e8590c"
        pdu: {proto: ICMP echo request, Source IP: 192.168.10.13, Destination IP: 192.168.20.80, Destination MAC: r1 eth1's MAC}
        tag: [Destination IP, Destination MAC]
      - {path: [web, sw2, r1, sw1, pc3], label: ICMP echo reply, color: "#c2255c", at: 2.6}
    tables: {"what each frame tells you": {set: [[ICMP echo, IP vs MAC destination, "routed (they differ) or local (they match)"]]}}
  - caption: "If a request gets no reply, the capture shows the who-has repeated with nothing coming back, and ip neigh shows that address INCOMPLETE or FAILED. Compare the target with the next hop the design expects."
```
<!-- /only -->

**Predict:** Compare `pc3`'s `ip -br addr`, `ip route` and ARP capture against a healthy host on
`192.168.10.0/24`. Which IP address is `pc3` ARPing for, and what does that tell you about its
configuration?

**Task 3.** Make `pc3` reach the server room.

## Part 4 — Ticket 4: the intranet

```mermaid
sequenceDiagram
  participant P as pc2
  participant S as srv (DNS)
  participant W as web (HTTP)
  P->>S: A intranet.pyite.lab?
  S-->>P: IP address
  P->>W: GET / (to that IP)
  W-->>P: intranet page
```

```bash on:pc2
curl -m 4 http://intranet.pyite.lab/
curl -m 4 http://192.168.20.80/
dig intranet.pyite.lab
```

```show
title: "Name first, then address: a healthy page load"
text: Step through what curl does for http://intranet.pyite.lab/ when everything works, and where each half leaves evidence.
simplifies: DNS retries, the TCP close and the HTTP headers other than Host are left out.
tables:
  "evidence for each half":
    columns: [half, read it with, healthy sign]
    rows: []
simulate:
  - caption: "curl first needs an address. pc2's resolver, /etc/resolv.conf, points at srv, so pc2 sends a DNS (Domain Name System) query for the name's A record to 192.168.20.5 port 53, through r1."
    send:
      - path: [pc2, sw1, r1, sw2, srv]
        label: "DNS query A?"
        color: "#1c7ed6"
        pdu: {proto: DNS query, Source IP: 192.168.10.12, Destination IP: 192.168.20.5, Destination port: 53, Question: intranet.pyite.lab A}
        tag: [Question]
  - caption: "srv answers with status NOERROR and one A record. Its log shows a query[A] line, then the answer line for the name."
    send:
      - path: [srv, sw2, r1, sw1, pc2]
        label: "DNS answer A"
        color: "#c2255c"
        pdu: {proto: DNS response, Source IP: 192.168.20.5, Source port: 53, Status: NOERROR, Answer: "intranet.pyite.lab A <address>"}
        tag: [Status, Answer]
    tables: {"evidence for each half": {set: [[name, "dig intranet.pyite.lab", "NOERROR, SERVER 192.168.20.5, the web team's address"]]}}
  - caption: "curl opens a TCP (Transmission Control Protocol) connection to the address in that answer, on port 80. It has no other way to find web: whatever the answer says is where it connects."
    send:
      - {path: [pc2, sw1, r1, sw2, web], label: "TCP SYN :80", color: "#e8590c"}
      - {path: [web, sw2, r1, sw1, pc2], label: "TCP SYN-ACK", color: "#c2255c", at: 2.6}
  - caption: "pc2 sends GET / with Host intranet.pyite.lab, and web replies with the page, hello from web."
    send:
      - {path: [pc2, sw1, r1, sw2, web], label: "HTTP GET /", color: "#e8590c"}
      - {path: [web, sw2, r1, sw1, pc2], label: "HTTP 200 · hello from web", color: "#c2255c", at: 2.6}
    tables: {"evidence for each half": {set: [[address and web, "curl http://192.168.20.80/", "the page, hello from web"]]}}
  - caption: "curl by name runs all four steps; curl by address skips the first two. When one works and the other doesn't, the difference is the name half: read dig's status, SERVER and ANSWER lines."
```

**Predict:** If the site opens by IP address but not by name, which layer is at fault, and what
three outcomes from `dig` distinguish a missing record, a wrong record and an unreachable resolver?

**Task 4.** Make `http://intranet.pyite.lab/` open from every office PC. Changes to
`/etc/dnsmasq.conf` take effect after restarting dnsmasq:

```bash on:srv
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done; dnsmasq --conf-file=/etc/dnsmasq.conf
```

The loop waits, for up to 10 seconds, until the old dnsmasq has exited: until then it still holds the
DHCP and DNS ports, and a new one started too early fails with `Address in use`.

**Close the tickets:** for each one, write a sentence for the user and a sentence for IT: what was
wrong, on which device, and how you'd stop it happening again.

## Implementation notes

- `pc1`'s lease and the static settings on `pc2` and `pc3` are lost if the lab restarts. That's
  fine here: the checks look at the running state.
<!-- only: srl -->
- dnsmasq is both the DHCP server and the DNS server, so one log shows both: DHCP lines start with
  `dnsmasq-dhcp`, and DNS lines show `query[A]` and the answer. For a name in dnsmasq's own config,
  the answer line reads `config <name> is <address>`.
<!-- /only -->
<!-- only: frr -->
- dnsmasq is both the DHCP server and the DNS server on `srv`, so one log shows both: DHCP lines
  start with `dnsmasq-dhcp`, and DNS lines show `query[A]` and the answer. For a name in dnsmasq's
  own config, the answer line reads `config <name> is <address>`.
- The DHCP relay is dnsmasq too, on its own box, because FRR has no DHCP relay and this lab's FRR
  image carries no relay program. On most networks the router itself is the relay (Cisco
  `ip helper-address`); `basics-dhcp-frr` Part 2 explains both.
<!-- /only -->
- dnsmasq checks that an address is unused (an ICMP echo) before offering it, so the offer can be delayed by that check ([dnsmasq manual](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html), --no-ping).

## Summary

- You took four tickets from the user's symptom to the layer and device where the packet stopped,
  using live evidence rather than guesses.
- Five layers of state must agree before a page opens by name, from the link up to DNS and the
  application. A test that passes rules out every layer below it.
- Compare what you see on the host with a known-good baseline: what the network design expects.
- Ask about scope and change before you test: who is affected, and what changed recently.
- A capture shows only what crossed one point. Captures on both sides of a device show whether the
  problem is in that device.
- Change one thing at a time, fix the root cause, and test again from the affected client.
- A good ticket note records the symptom, scope, evidence, cause, fix and prevention, so the next
  engineer can use it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Known-good baseline | What the network design expects, put side by side with what the host shows | A repeatable troubleshooting method |
| Root cause | The underlying service or configuration to repair; a manual workaround on one workstation is not a fix | A repeatable troubleshooting method |
| Bottom-up | Check the link, then addressing, then routing, then names and the application | Reading the diagnostic tools |
| Top-down | Start at the application and work down | Reading the diagnostic tools |
| Divide and conquer | Start in the middle, and go up or down depending on the result | Reading the diagnostic tools |
| Follow the path | Test or capture hop by hop from the source toward the destination | Reading the diagnostic tools |
| Scope | Who and what is affected: one user, one LAN or everyone | Reading the diagnostic tools |
| Port mirroring | A switch copies one port's traffic to another port for capture | Reading the diagnostic tools |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check basics-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check basics-troubleshooting-frr
```
<!-- /only -->

## Further consideration

1. For each ticket, write down where the fault actually was and whether a person or a process put
   it there. What would you change about how this office sets up PCs so the same kind of ticket
   can't come back?
2. Ticket 4 looked like a web server problem to the users. What single test tells you, in seconds,
   whether a "website down" ticket is about the server itself or about something the client relies
   on to reach it?
3. For ticket 1, which device along the path gave you the evidence, and which devices saw nothing
   at all? What would you monitor to catch the same ticket before a user noticed?
4. Write the five commands you'd run, in order, for any "my PC has no network" ticket.

## Reference

- [RFC 1122 §3.3.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1): how a host chooses between direct delivery and its gateway
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): Address Resolution Protocol (ARP)
- [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131.html): DHCP and relay agents
- [RFC 1542 §4.1.1](https://www.rfc-editor.org/rfc/rfc1542.html#section-4.1.1): BOOTP/DHCP relay agent behavior, giaddr
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html): DNS concepts
- [RFC 1035 §4.2](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.2): DNS over UDP and TCP port 53
- [RFC 919 §7](https://www.rfc-editor.org/rfc/rfc919.html#section-7): the limited broadcast is never forwarded
- [RFC 3927](https://www.rfc-editor.org/rfc/rfc3927.html): IPv4 link-local addresses, 169.254/16
- [InformIT, Troubleshooting Methods for Cisco IP Networks](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=3): bottom-up, top-down, divide and conquer, follow the path, compare configurations
- [Linux ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): neighbor states; [kernel operational states](https://www.kernel.org/doc/html/latest/networking/operstates.html): carrier and LOWER_UP
- [dnsmasq manual](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): DHCP, DNS and logging configuration
