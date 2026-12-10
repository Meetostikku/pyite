# Client connectivity troubleshooting

## Scenario

You're on the helpdesk for a small office. Local area network (LAN) A holds the office PCs, and the
server room holds the Dynamic Host Configuration Protocol (DHCP) and Domain Name System (DNS)
server (`srv`) and the intranet web server (`web`). Router `r1` connects the two, and a small box
on LAN A, `relay`, passes LAN A's DHCP requests to `srv`. Four tickets are waiting:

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
| `r1` | router (FRR) | eth1 `192.168.10.1/24`; eth2 `192.168.20.1/24` |
| `relay` | the DHCP relay for LAN A (dnsmasq in relay mode) | `192.168.10.2`; config in `/etc/dnsmasq.conf` |
| `srv` | DHCP and DNS server (dnsmasq) | `192.168.20.5`; config in `/etc/dnsmasq.conf` |
| `web` | intranet web server | `192.168.20.80` |

The office uses `192.168.10.0/24` for LAN A and `192.168.20.0/24` for the server room. DHCP hands
out `.100`–`.150` on LAN A.

## Concepts for this lab

Troubleshooting is not guessing: it is ruling out layers in order using live evidence. Every ticket
in this lab tests one of the core client-connectivity mechanisms from this module, and your job is
to move systematically from the user's symptom to the exact layer and device where the packet stops.
For full protocol background, see `basics-reading-addressing-arp` and `basics-reading-dhcp-dns`.

### A repeatable troubleshooting method

When a user reports "the network is down" or "the website won't open", start with three habits
that prevent wasted time:

- **Isolate by layer (bottom-up or divide-and-conquer):** Test from the physical/link state up
  through addressing, local LAN reachability, off-subnet routing, and finally DNS and the
  application. Each passing test eliminates every layer below it.
- **Compare observed state against a known-good baseline:** Read the host's live addressing,
  routing table, neighbour cache, and DNS responses side by side with what the network design
  expects, rather than assuming a setting is right because someone configured it yesterday.
- **Change one variable at a time and fix the root cause:** After each change, re-test from the
  affected client. Always repair the underlying service or configuration rather than applying a
  manual workaround on a single workstation.

### The five-layer client connectivity stack

For a host to open an intranet web page by name, five layers of state must all agree:

1. **Link and interface:** The Ethernet interface must be administratively `UP` with `LOWER_UP`
   carrier detected, confirming Layer 1/2 connectivity to the access switch.
2. **IPv4 address, prefix length and DHCP:** The host needs a valid Internet Protocol version 4
   (IPv4) address inside its LAN's subnet and the exact Classless Inter-Domain Routing (CIDR)
   prefix length used by its neighbours and router, installed either statically or via **DHCP**
   (Request for Comments, RFC, 2131). Because routers never forward `255.255.255.255` broadcasts, a
   DHCP server on another subnet relies on a **DHCP relay agent** (RFC 1542), usually on the router
   and here on the `relay` box, to listen on User Datagram Protocol (UDP) port 67, stamp its
   client-facing interface IP into `giaddr`, and forward unicast requests to the server and replies
   back to the client.
3. **Near-or-far decision and Address Resolution Protocol (ARP):** Before transmitting any IPv4
   packet, the host compares the destination against its connected subnet route using its prefix
   length (RFC 1122 §3.3.1). Destinations inside the connected prefix are treated as local and
   trigger an ARP Request (RFC 826) for the destination's own IP; destinations outside it fall
   through to the `default` route and trigger an ARP Request for the **default gateway**. Watching
   *which IP* appears in an ARP capture immediately reveals whether the host considers a
   destination near or far, and whether the target replied.
4. **End-to-end routing and reachability:** Internet Control Message Protocol (ICMP) `ping` and
   `traceroute` verify bidirectional Layer 3 forwarding by raw IP address, bypassing name
   resolution completely. Testing both the local gateway and a remote server IP separates a local
   LAN issue from an off-subnet routing issue.
5. **DNS resolution and application:** The stub resolver (`/etc/resolv.conf`) sends a UDP port 53
   query to its DNS server (RFC 1034) to turn the hostname into an `A` record. Comparing a web
   request by hostname (`curl http://<name>/`) against the same request by IP address
   (`curl http://<ip>/`) and inspecting the raw `dig <name>` answer cleanly separates name
   resolution from the web server itself.

### Reading the diagnostic tools

Each command in this lab exposes one layer of state:

- **`ip -br addr show eth1`:** Prints interface name, operational state (`UP`), and IPv4 address
  with its CIDR prefix length. An interface with no `inet` address has neither a static IP nor an
  active DHCP lease.
- **`ip route`:** Lists the kernel-installed connected subnet route (`proto kernel scope link`) and
  the `default via <gateway> dev eth1` route used for all off-subnet traffic.
- **`ip neigh`:** Displays the Linux ARP cache and Neighbor Unreachability Detection (NUD) state:
  `REACHABLE` or `STALE` confirms a Layer 2 reply was received, whereas `INCOMPLETE` or `FAILED`
  means ARP requests went unanswered.
- **`/var/log/dnsmasq.log` and `/etc/dnsmasq.conf` (on `relay`):** The configuration's
  `dhcp-relay=<giaddr>,<server>` line says which address the relay stamps into `giaddr` and where it
  sends requests. The log has a `DHCP relay from <giaddr> to <server>` line when the relay starts and
  a `DHCP relay at <giaddr> -> <server>` line for each message it passes on. Comparing the relay's
  log against `/var/log/dnsmasq.log` on `srv`, and capturing on the `r1`–`sw2` link, pinpoints
  whether packets are reaching the relay, leaving the relay, arriving at the server, or returning.
- **`dig <name>` and `curl`:** In `dig`, inspect `status:` (`NOERROR`, `NXDOMAIN`, `SERVFAIL`, or
  a timeout), the `SERVER:` line (confirming which resolver answered), and the `ANSWER SECTION`
  record. In `curl`, a timeout or connection error by name combined with a working response by IP
  isolates the issue to DNS.

<details class="deeper"><summary>Going deeper: choosing a method</summary>

Every method has the same aim: cut the number of places the fault could be, as fast as possible.
Which one is fastest depends on what you already know.

| Method | How it works | Fits when |
|---|---|---|
| Bottom-up | check link, then addressing, then routing, then names and the application | the symptom is vague ("no network") |
| Top-down | start at the application and work down | the symptom names an application, and lower layers are probably fine |
| Divide and conquer | start in the middle, often with a `ping` by address, and go up or down depending on the result | you want to halve the search with each test |
| Follow the path | test or capture hop by hop from the source toward the destination | traffic crosses several devices |
| Compare with a working case | put a failing host's output beside a working one's and look for differences | a similar host works |

Before any test, two questions narrow things down. **Scope:** is it one user, one LAN or everyone?
A fault that hits one PC is usually on that PC or its port; one that hits everyone is usually in a
shared service or device. **Change:** what changed recently? Many faults follow a change, and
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

## Before you start

Finish `basics-ipv4-addressing-frr` (addresses, masks, gateways), `basics-ethernet-arp-frr` (Ethernet and
ARP), `basics-ping-traceroute-frr` (ICMP), `basics-dhcp-frr` (DHCP and relays) and `basics-dns` (DNS).
Every fault in this lab is one you've seen before.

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
| Did DHCP get relayed? | `udhcpc -i eth1 -n -q` | `/var/log/dnsmasq.log` on `relay`, a capture on the `r1`–`sw2` link |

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
| no `inet` address, or one starting `169.254.` | the PC never got an address: look at DHCP |
| a prefix length different from its neighbours' | the PC's idea of "near" is wrong (`basics-ipv4-addressing-frr`, Part 3) |
| `ip neigh` shows `INCOMPLETE` or `FAILED` | an ARP question got no answer: wrong address, or the device is unreachable |
| ARP requests for a far address | the mask is too short, so the PC thinks a far host is near |
| `dig` says `status: NXDOMAIN` | the name doesn't exist on the DNS server |
| `dig` says `NOERROR`, but with the wrong address | DNS is answering, with a wrong record |
| `dig` says `communications error to … timed out`, then `no servers could be reached` | the PC can't reach its DNS server at all |

Change one thing at a time, then test again from the user's PC. Fix the cause, not the symptom: a
user's PC with a hand-typed address isn't a fix for broken DHCP.

## Part 1 — Ticket 1: the new laptop

```mermaid
flowchart LR
  P["pc1"] -->|broadcast| S1["sw1"] --> RL["relay"] -->|unicast| R["r1"] --> S2["sw2"] --> D["srv"]
```

```bash on:pc1
udhcpc -i eth1 -n -q
ip -br addr show eth1
```

```bash on:relay
tail -n 20 /var/log/dnsmasq.log
cat /etc/dnsmasq.conf
```

Check `srv`'s log too (**The DHCP and DNS server's log** in **Tests**).

**Predict:** `pc1` has no address. Comparing `pc1`, `relay`'s log and configuration, and `srv`'s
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

**Predict:** If the site opens by IP address but not by name, which layer is at fault, and what
three outcomes from `dig` distinguish a missing record, a wrong record and an unreachable resolver?

**Task 4.** Make `http://intranet.pyite.lab/` open from every office PC. Changes to
`/etc/dnsmasq.conf` take effect after restarting dnsmasq:

```bash on:srv
pkill dnsmasq; dnsmasq --conf-file=/etc/dnsmasq.conf
```

**Close the tickets:** for each one, write a sentence for the user and a sentence for IT: what was
wrong, on which device, and how you'd stop it happening again.

## Implementation notes

- `pc1`'s lease and the static settings on `pc2` and `pc3` are lost if the lab restarts. That's
  fine here: the checks look at the running state.
- dnsmasq is both the DHCP server and the DNS server on `srv`, so one log shows both: DHCP lines
  start with `dnsmasq-dhcp`, and DNS lines show `query[A]` and the answer. For a name in dnsmasq's
  own config, the answer line reads `config <name> is <address>`.
- The DHCP relay is dnsmasq too, on its own box, because FRR has no DHCP relay and this lab's FRR
  image carries no relay program. On most networks the router itself is the relay (Cisco
  `ip helper-address`); `basics-dhcp-frr` Part 2 explains both.
- dnsmasq pings an address before offering it, so a working DHCP exchange can take a second or two.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-troubleshooting-frr
```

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

- [RFC 1122 §3.3.1](https://www.rfc-editor.org/rfc/rfc1122#section-3.3.1): how a host chooses between direct delivery and its gateway
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): Address Resolution Protocol (ARP)
- [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131): DHCP and relay agents
- [RFC 1542](https://www.rfc-editor.org/rfc/rfc1542): BOOTP/DHCP relay agent behaviour
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034): DNS concepts
- [dnsmasq manual](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): DHCP, DNS and logging configuration
