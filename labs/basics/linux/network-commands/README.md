# The network commands: ip, ss, ping and traceroute

## Introduction

**What these tools are.** A Linux host keeps its network state in the running kernel: its
interfaces, its addresses, its routes and its table of neighbors' Media Access Control (MAC) addresses. None of it shows
unless you ask. `ip` reads and changes those tables, and `ss` (socket statistics) lists the programs
that wait for connections, and the conversations they have. The module's first lesson,
`basics-primer`, named the jobs a host does to send one packet; these are the commands that show
each job's result on a real host.

**Where they came from.** ip and ss come from the iproute2 package. ss was written by Alexey Kuznetsov, and its manual describes it as showing information similar to netstat, with more Transmission Control Protocol (TCP) and state information than other tools ([ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html)).

**Where they're used today.** The same commands work on the routers in these labs, not only on the
hosts: FRRouting (FRR), the router software here, runs on GNU/Linux and the Berkeley Software Distribution (BSD) family ([FRR documentation,
About](https://docs.frrouting.org/en/latest/about.html)).

**Where this lab fits.** This is the first of four labs in the series "Linux network tools for
labs". `basics-linux-tcpdump` watches packets, `basics-linux-socat` talks to ports, and
`basics-linux-scripting` repeats a test in a loop. Every later lab uses this one's commands.

## Before you start

- `shell-first-steps-users-processes`: root, `ps` and `kill`; the background pinger is stopped.
- The basics labs named in the table of ip commands below: MAC addresses and the Address Resolution Protocol (ARP), IPv4 addresses and prefix lengths, and the default gateway. This lab shows the commands that read them, and gives each idea only one line.

## Scenario

This lab is the one every later lab leans on. You read `h1`'s interfaces, addresses, routes and neighbors with the `ip` command, see which programs on `h2` wait for connections with `ss`, and then change things: `h1` has a second cable to `r1`, `eth2`, that is down and has no address. You bring it up, address it, and add a route that sends traffic for `r1`'s loopback address out of it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine | `eth1` `192.168.1.10/24`, gateway `192.168.1.1`; `eth2` down, to become `192.168.3.10/24` |
| `r1` | FRRouting (FRR) router | joins the networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24`, `eth3` `192.168.3.1/24`, `lo` `10.255.0.1/32` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### One command, several objects

`ip` is the Linux tool for the network. Its first word after `ip` is the **object** you want, and each object is one idea from `basics`:

| You type | Object | The idea | Where it was taught |
|---|---|---|---|
| `ip link` | interfaces, layer 2 | is the cable up? what is my Media Access Control (MAC) address? | `basics-ethernet-arp` |
| `ip addr` | addresses on interfaces, layer 3 | which Internet Protocol (IP) addresses and prefix lengths do I have? | `basics-ipv4-addressing` |
| `ip route` | the routing table | where do I send a packet for this destination? | `basics-ipv4-addressing`, `routing-static` |
| `ip neigh` | the neighbor cache of the Address Resolution Protocol (ARP) | which MAC address belongs to this IP address on my link? | `basics-ethernet-arp` |

After the object comes a verb: `show` (the default, so `ip route` means `ip route show`), `add`, `del`, `replace`, `set`. Two options make output easier: `-br` (brief) prints one line per interface, and `-4` or `-6` limits it to one IP version. `ip route get ADDRESS` asks the kernel which route it would use for one destination, which is the fastest way to answer "why does my traffic go that way?".

### What `ip` changes, and for how long

`ip` changes the running kernel immediately, and only until the machine restarts. Full Linux distributions keep permanent settings in files that are applied at boot; in PYITE, each node's startup script (`/pyite-init.sh` on hosts) does that job. That is why a lab you restart comes back in its starting state.

### Sockets and `ss`

A program that talks on the network opens a **socket**: an endpoint the kernel tracks by protocol, address and port. A server's socket waits in state `LISTEN`; each connection made with it is a separate socket in state `ESTAB` (established). `ss` (socket statistics) lists them. The options you'll type most:

| Option | Means |
|---|---|
| `-t`, `-u` | Transmission Control Protocol (TCP), User Datagram Protocol (UDP) sockets |
| `-l` | only listening sockets |
| `-n` | numbers, not names (port `80`, not `http`) |
| `-p` | the process that owns each socket |

So `ss -lntp` reads "listening, numeric, TCP, with processes", and `ss -nt` shows current TCP connections. You will see `ss -lntu` as the **Listeners** view when you click a host.

The older tool, netstat, is in its own manual's words mostly obsolete: ss replaces it, and ip route replaces netstat -r ([netstat(8)](https://man7.org/linux/man-pages/man8/netstat.8.html)).

### `ping` and `traceroute`


```figure
type: header
title: "ICMP echo request, as h1's ping sends it"
note: "Layout from RFC 792."
fields:
  - {name: Type, bits: 8, value: 8, highlight: true, about: "8 is echo request, 0 is echo reply"}
  - {name: Code, bits: 8, value: 0, about: "Always 0 for echo"}
  - {name: Checksum, bits: 16, about: "Covers the ICMP message"}
  - {name: Identifier, bits: 16, about: "One ping run: ping's id in tcpdump"}
  - {name: Sequence Number, short: Sequence, bits: 16, highlight: true, about: "Counts up by one: icmp_seq in ping's output"}
  - {name: Data, bits: var, about: "56 bytes by default, including a timestamp for the round trip"}
```
`ping` sends Internet Control Message Protocol (ICMP) echo requests and times the replies; `traceroute` sends packets whose Time to Live (TTL) runs out one router further each time, so each router reports itself. `basics-ping-traceroute` takes both apart.

Here you just need the options the course uses everywhere: `ping -c 3` (stop after three), `-W 1` (wait at most one second for each reply), `-I eth2` (send out of this interface), and `traceroute -n -q1 -w1` (numbers only, one probe per hop, one-second wait).

## Part 1 — Reading the host's network state

### The idea

Every connectivity problem starts with the same four questions, bottom to top: is the interface up, does it have the right address, is there a route, and does the neighbor answer ARP? `ip` answers each one in a line or two.

```mermaid
flowchart TD
  A["ip -br link<br/>cable up?"] --> B["ip -br addr<br/>right address?"]
  B --> C["ip route / ip route get<br/>a route there?"]
  C --> D["ip neigh<br/>next hop's MAC known?"]
  D --> E["ping, traceroute<br/>does it answer?"]
```

**Predict.** `h1` has two cables to `r1`, but only one network works. Which of the four questions will show what is wrong with the other one?

### See it

```bash on:h1
ip -br link
ip -br addr
```

```text
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP> 
eth0@if7301      UP             02:42:ac:14:14:08 <BROADCAST,MULTICAST,UP,LOWER_UP> 
eth1@if7304      UP             aa:c1:ab:20:e8:41 <BROADCAST,MULTICAST,UP,LOWER_UP> 
eth2@if7308      DOWN           aa:c1:ab:99:cd:92 <BROADCAST,MULTICAST> 
lo               UNKNOWN        127.0.0.1/8 ::1/128 
eth0@if7301      UP             172.20.20.8/24 3fff:172:20:20::8/64 fe80::42:acff:fe14:1408/64 
eth1@if7304      UP             192.168.1.10/24 fe80::a8c1:abff:fe20:e841/64 
eth2@if7308      DOWN           
```

Column by column: the interface name (`@if7304` is the number of the other end of the virtual cable inside the PYITE virtual machine (VM); ignore it), the state, then the MAC address (`ip -br link`) or the addresses (`ip -br addr`). The flags in `< >` say what the interface is doing: `UP` means an administrator turned it on, `LOWER_UP` means the cable has a signal. `eth2` has neither, and no address.

`lo` is the **loopback**, an interface that only talks to the machine itself.

`eth0` is the management network, as in `shell-first-steps-files-and-pipes`. The `fe80::` addresses are IPv6 link-local addresses every interface gets by itself.

On other Linux machines you may also see `gre0`, `gretap0`, `erspan0` or `tunl0`, all `DOWN`: by default the kernel creates these fallback tunnel devices in every network namespace when the tunnel modules load. PYITE's VM keeps them out of lab nodes by setting [fb_tunnels_only_for_init_net](https://docs.kernel.org/admin-guide/sysctl/net.html) to `1`.

The full forms show more. `ip addr show dev eth1`:

```bash on:h1
ip addr show dev eth1
```

```text
7305: eth1@if7304: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default 
    link/ether aa:c1:ab:20:e8:41 brd ff:ff:ff:ff:ff:ff link-netnsid 1
    altname clab-o-fe1c283b8dc1833b
    inet 192.168.1.10/24 scope global eth1
       valid_lft forever preferred_lft forever
    inet6 fe80::a8c1:abff:fe20:e841/64 scope link proto kernel_ll 
       valid_lft forever preferred_lft forever
```

`mtu 1500` is the largest packet the link takes (`basics-packets`); `link/ether` is the MAC address and `brd ff:ff:ff:ff:ff:ff` the Ethernet broadcast address; `inet` is the IPv4 address with its prefix length; `scope global` means usable beyond this link; `valid_lft forever` means the address never expires (a leased address would have a lifetime that counts down).

Now the routing table, the neighbors, and one route lookup:

```bash on:h1
ip route
ip neigh
ip route get 192.168.2.10
```

```vendors
ios-xe:
  cmd: show ip route
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-s1.html
junos:
  cmd: show route
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

```text
default via 192.168.1.1 dev eth1 
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.8 
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10 
192.168.1.1 dev eth1 lladdr aa:c1:ab:de:d6:75 REACHABLE 
192.168.2.10 via 192.168.1.1 dev eth1 src 192.168.1.10 uid 0 
    cache 
```

Read each route as a sentence. "`192.168.1.0/24` is directly on `eth1`; the kernel added it (`proto kernel`) when the address was set, and `h1` uses source address `192.168.1.10` there." "For anything else (`default`), send it via the gateway `192.168.1.1` out of `eth1`." `ip neigh` says `h1` knows the gateway's MAC address and has heard from it recently (`REACHABLE`; later it turns `STALE`). `ip route get` confirms: `h2` is reached via `192.168.1.1`, egress interface `eth1`.

```show
title: "One ping, from route lookup to reply"
text: "Simulated: what h1 does before its first echo request leaves, then the round trip. Live mode animates your real pings on h1–r1."
live: {link: "h1:eth1", filter: "icmp or arp", label: "ICMP/ARP", color: "#e8590c"}
tables:
  "h1: ip route get 192.168.2.10":
    columns: [route, "matches?", prefix length]
    rows: []
  "h1: ip neigh":
    columns: [address, MAC, state]
    rows: []
simulate:
  - caption: ping asks the kernel for a route. 192.168.1.0/24 does not contain 192.168.2.10; the default route 0.0.0.0/0 contains everything.
    tables: {"h1: ip route get 192.168.2.10": {set: [["192.168.1.0/24 dev eth1", "no", "24"], ["default via 192.168.1.1", "yes", "0"]]}}
  - caption: The route says next hop 192.168.1.1. h1 needs its MAC address, so it broadcasts an ARP request on eth1.
    send:
      - {from: h1, to: r1, label: "ARP who-has .1.1", color: "#1c7ed6"}
  - caption: r1 answers with its eth1 MAC address, and h1 stores it in the neighbor table.
    send:
      - {from: r1, to: h1, label: "ARP is-at", color: "#1c7ed6"}
    tables: {"h1: ip neigh": {set: [["192.168.1.1", "aa:c1:ab:…", "REACHABLE"]]}}
  - caption: Now the echo request leaves eth1, addressed to h2 at layer 3 and to r1's MAC at layer 2. r1 forwards it out of eth2.
    send:
      - {path: [h1, r1, h2], label: "echo request", color: "#e8590c"}
  - caption: h2 replies along the reverse path. Later pings skip the ARP step until the entry goes stale.
    send:
      - {path: [h2, r1, h1], label: "echo reply", color: "#c2255c"}
```

Confirm the path with `traceroute`, and the replies with `ping`:

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
ping -c3 192.168.2.10
```

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.042 ms
 2  192.168.2.10  0.022 ms
PING 192.168.2.10 (192.168.2.10) 56(84) bytes of data.
64 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=0.035 ms
64 bytes from 192.168.2.10: icmp_seq=2 ttl=63 time=0.051 ms
64 bytes from 192.168.2.10: icmp_seq=3 ttl=63 time=0.041 ms

--- 192.168.2.10 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2067ms
rtt min/avg/max/mdev = 0.035/0.042/0.051/0.006 ms
```

### What happened

Each `ip` command read one of the kernel's tables, the same ones you read raw under `/proc` in `shell-first-steps-files-and-pipes`, and printed it with names. Together they tell the whole story of a ping: the route said "via `192.168.1.1` on `eth1`", the neighbor table supplied that gateway's MAC address for the Ethernet header, and the interface was up to carry it. `traceroute` showed the one router on the way.

<details class="deeper"><summary>Going deeper: every state ip neigh can show</summary>

The neighbor cache is not just "known" or "unknown". Linux runs a small state machine for every
entry, so it can keep using a MAC address without asking again on every packet, yet notice when the
neighbor goes away.

| State | Means | What happens next |
|---|---|---|
| `INCOMPLETE` | an ARP request went out, no reply yet | retried about once a second (3 tries by default), then `FAILED` |
| `REACHABLE` | confirmed recently, by an ARP reply or by confirmation from the layer above | after about 30 seconds (randomized between 15 and 45) it becomes `STALE` |
| `STALE` | probably still right, not confirmed lately | still used; the next packet sent to it moves it to `DELAY` |
| `DELAY` | in use, waiting a few seconds for proof it's alive | confirmation → `REACHABLE`; none in 5 seconds → `PROBE` |
| `PROBE` | asking directly with unicast ARP requests | reply → `REACHABLE`; no reply → `FAILED` |
| `FAILED` | nobody answered | packets to that next hop are dropped with "host unreachable" |
| `PERMANENT` | typed in by hand (`ip neigh add`) | never expires |

The design goal is to avoid an ARP broadcast for every packet while still noticing a dead
neighbor within seconds. The timers live under `/proc/sys/net/ipv4/neigh/<interface>/` (for
example `base_reachable_time_ms`), so you can read them the way `shell-first-steps-files-and-pipes` read `ip_forward`.

</details>

```quiz
question: "ip route on h1 shows default via 192.168.1.1 dev eth1. Where does a packet for 192.168.2.10 go?"
choices:
  - text: "Out eth1 to the gateway 192.168.1.1 (r1), because no more specific route matches"
    correct: true
    why: "192.168.2.0/24 isn't directly connected, so the default route decides; ip route get shows the same choice."
  - text: "Out eth0, the management network"
    why: "eth0 only carries 172.20.20.0/24; the default route names eth1."
  - text: "Nowhere: there's no route for 192.168.2.0/24"
    why: "The default route matches anything without a better route."
```

```quiz
question: "h1's eth2 shows state DOWN and no address. Which of the four questions fails first for that network?"
choices:
  - text: "Is the interface up? Everything above it depends on that"
    correct: true
    why: "Bottom to top: link up, address, route, neighbor. No address or route can work on a down link."
  - text: "Does the neighbor answer ARP?"
    why: "ARP can't even be tried until the link is up and has an address."
  - text: "Is there a route?"
    why: "The connected route appears only once the interface has an address, after it's up."
```

## Part 2 — Who is listening: `ss`

### The idea

"Connection refused" means no program is listening on that port. Before you blame the network, check the server: `ss` shows every port it listens on and which program owns each one.

```mermaid
flowchart LR
  C["client socket<br/>h1:33625"] -- "connect" --> L["LISTEN<br/>h2:80"]
  L -. "accept: a new<br/>ESTAB socket" .-> E["ESTAB<br/>h2:80 ↔ h1:33625"]
```

**Predict.** `h2` runs a web server, an iperf3 bandwidth-test server and a few small listeners. Which TCP ports do you expect `ss -lntp` to show?

```bash on:h2
ss -lntp
ss -lnup
```

```vendors
ios-xe:
  cmd: show tcp brief
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
```

```text
State  Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess                         
LISTEN 0      4096      127.0.0.11:36971      0.0.0.0:*                                   
LISTEN 0      5            0.0.0.0:80         0.0.0.0:*    users:(("python3",pid=22,fd=3))
LISTEN 0      4096               *:5201             *:*    users:(("iperf3",pid=12,fd=3)) 
LISTEN 0      5                  *:22               *:*    users:(("socat",pid=18,fd=5))  
LISTEN 0      5                  *:443              *:*    users:(("socat",pid=23,fd=5))  
State  Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess                       
UNCONN 0      0         127.0.0.11:50877      0.0.0.0:*                                 
UNCONN 0      0                  *:53               *:*    users:(("socat",pid=24,fd=5))
```

`Local Address:Port` is where the socket listens. `0.0.0.0` or `*` means "on every address this host has"; `127.0.0.11` is the container's own name-server helper from `shell-first-steps-files-and-pipes`, reachable only inside `h2`. `Peer Address:Port` is `*` because nobody is connected yet. `Send-Q` on a listening socket is how many connections may wait to be accepted. UDP has no connections, so its sockets show `UNCONN`. The `Process` column names the owner and its process identifier (PID), the same PIDs `ps` shows.

<details class="deeper"><summary>Going deeper: the TCP states ss shows, and what the queues mean</summary>

`ss -nt` (without `-l`) lists connections, and each one is in a state of TCP's state machine
(Request for Comments, RFC, 9293 §3.3.2). The ones you'll actually catch:

| State | Means | Worth noticing when |
|---|---|---|
| `SYN-SENT` | this side sent a synchronize (SYN) segment, waiting for the `SYN-ACK` | many of them: the far end or a firewall isn't answering |
| `SYN-RECV` | a server got a `SYN` and answered, waiting for the final `ACK` | a great many of them can mean a SYN flood |
| `ESTAB` | open, data can flow | normal |
| `FIN-WAIT-1/2` | this side closed, waiting for the other | lingering: the other side never closes |
| `CLOSE-WAIT` | the other side closed, *this* program hasn't yet | piling up: a bug in the local program, which forgets to close |
| `TIME-WAIT` | closed, kept briefly so stray late segments are recognized | normal after many short connections; Linux keeps each for 60 seconds |

On a connection (not a listener) the two queue columns count **bytes**: `Recv-Q` is data that has
arrived but the program hasn't read yet, and `Send-Q` is data sent but not yet acknowledged by the
other side. A growing `Recv-Q` means the local program is too slow; a growing `Send-Q` means the
network or the far end is. On a listener, `Recv-Q` is the number of finished handshakes waiting to
be accepted and `Send-Q` the maximum allowed, the backlog.

</details>

```show
title: "A connection to a listening socket"
text: "What ss on h2 showed in one run while a client on h1 held a connection to port 80. Live mode animates your real TCP port 80 traffic on r1–h2."
simplifies: "Ports from a throwaway run of this lab (ss from iproute2 6.9.0 on h1 and h2); yours will differ."
live: {link: "h2:eth1", filter: "tcp port 80", label: "TCP :80", color: "#e8590c"}
tables:
  "h2: ss -nt (port 80)":
    columns: [state, local, peer]
    rows:
      - [LISTEN, "0.0.0.0:80", "*"]
simulate:
  - caption: The web server's socket waits in LISTEN on port 80. No one is connected.
  - caption: curl on h1 sends a SYN to port 80. Because a socket listens there, h2's kernel answers SYN-ACK.
    send:
      - {path: [h1, r1, h2], label: "SYN :80", color: "#1c7ed6"}
      - {path: [h2, r1, h1], label: "SYN-ACK", color: "#1c7ed6", at: 0.9}
  - caption: The handshake completes and the kernel creates a second socket, ESTAB, just for this conversation.
    tables: {"h2: ss -nt (port 80)": {set: [[ESTAB, "192.168.2.10:80", "192.168.1.10:33625"]]}}
  - caption: "The page is sent and both sides close. The ESTAB socket goes; LISTEN stays for the next client. h1, which closed first, keeps its end a while as TIME-WAIT: ss -tan on h1 lists it."
    send:
      - {path: [h2, r1, h1], label: "hello from h2", color: "#c2255c"}
    tables: {"h2: ss -nt (port 80)": {del: [ESTAB]}}
```

**Task 1.** Find the TCP port `h2`'s `iperf3` server listens on, and write the number into `/root/answers/iperf-port` on `h1`:

```bash on:h1
echo YOUR-ANSWER > /root/answers/iperf-port
```

### What happened

ss asked the kernel for its socket table and matched each socket to the process holding it. Every service has to open a listening socket before anyone can connect, so this one command tells you what a machine offers to the network. Later labs use iperf3 on port 5201 for every throughput test.

```quiz
question: "ss -lntp on h2 shows 0.0.0.0:80 owned by a web server. What does 0.0.0.0 mean?"
choices:
  - text: "It listens on every address h2 has"
    correct: true
    why: "A socket bound to 127.0.0.11 would be reachable only inside h2."
  - text: "Nobody can connect yet"
    why: "LISTEN means anyone who can reach an address on h2 can connect to port 80."
  - text: "The service is broken"
    why: "0.0.0.0 is the normal wildcard for 'any local address'."
```

```quiz
question: "curl to a port on h2 says 'connection refused'. What should you check first on h2?"
choices:
  - text: "ss -lnt: is anything listening on that port?"
    correct: true
    why: "Refused means h2 answered with a reset: the network worked, but no listener."
  - text: "The route on h1"
    why: "A routing problem would time out, not be refused; h2 answered."
  - text: "h2's ARP table"
    why: "The reset proves frames got through both ways."
```

## Part 3 — Changing things: up, address, route

### The idea

Reading is half the job. The other half is the same objects with a verb: `ip link set DEV up`, `ip addr add ADDRESS/LEN dev DEV`, `ip route add PREFIX via GATEWAY`. Order matters, and each step depends on the one before: no route works over an interface that is down.

```mermaid
flowchart LR
  L["ip link set eth2 up<br/>layer 2 on"] --> A["ip addr add 192.168.3.10/24 dev eth2<br/>address + connected route"]
  A --> R["ip route add 10.255.0.1/32 via 192.168.3.1<br/>a more specific route"]
```

```show
title: "eth2: up, address, route"
text: What each of Tasks 2 and 3 changes on h1, as the commands print it, and the routing table it changes.
simplifies: Output from the lab's own run, trimmed. The management route on eth0 is left out of the table.
scene:
  - {type: terminal, host: "root@h1", prompt: "#", from: "basics-linux-network-commands, iproute2 on pyite/host"}
  - type: table
    from: "basics-linux-network-commands: h1's ip route before and after"
tables:
  "h1: ip route":
    columns: [prefix, via, dev]
    rows:
      - [default, "192.168.1.1", eth1]
      - ["192.168.1.0/24", "-", eth1]
simulate:
  - caption: ip link set eth2 up turns the interface on, and ip addr add gives it an address. ip -br addr shows both.
    run:
      cmd: ip link set eth2 up; ip addr add 192.168.3.10/24 dev eth2; ip -br addr show eth2
      out: "eth2@if7308      UP             192.168.3.10/24 fe80::a8c1:abff:fe99:cd92/64"
      hl: {"UP": ok, "192.168.3.10/24": ok}
  - caption: The kernel added the connected route for 192.168.3.0/24 by itself. Nobody typed it.
    run:
      cmd: ip route
      out: |
        default via 192.168.1.1 dev eth1
        192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10
        192.168.3.0/24 dev eth2 proto kernel scope link src 192.168.3.10
      hl: {"192.168.3.0/24 dev eth2 proto kernel": ok}
    tables: {"h1: ip route": {set: [["192.168.3.0/24", "-", eth2]]}}
    mark: {"h1: ip route": {"192.168.3.0/24": ok}}
  - caption: Before Task 3, r1's loopback goes by the default route, out of eth1.
    run:
      cmd: ip route get 10.255.0.1
      out: "10.255.0.1 via 192.168.1.1 dev eth1 src 192.168.1.10 uid 0"
      hl: {"via 192.168.1.1 dev eth1": info}
    mark: {"h1: ip route": {default: info}}
  - caption: The /32 host route matches all 32 bits, so it beats the default's 0. The source address changes with the interface.
    run:
      cmd: ip route add 10.255.0.1/32 via 192.168.3.1; ip route get 10.255.0.1
      out: "10.255.0.1 via 192.168.3.1 dev eth2 src 192.168.3.10 uid 0"
      hl: {"via 192.168.3.1 dev eth2": ok, "src 192.168.3.10": ok}
    tables: {"h1: ip route": {set: [["10.255.0.1/32", "192.168.3.1", eth2]]}}
    mark: {"h1: ip route": {"10.255.0.1/32": ok, default: null}}
```

**Predict.** Before you touch `eth2`: `r1` owns `192.168.3.1`. Will `ping 192.168.3.1` from `h1` get replies now, with `eth2` down? Through which interface?

```bash on:h1
ping -c1 -W1 192.168.3.1
ping -c1 -W1 -I eth2 192.168.3.1
```

The first ping works: `h1` has no route for `192.168.3.0/24`, so it uses the default route via `eth1`, and `r1` answers for any address it owns, whichever interface the request arrived on. The second, forced out of `eth2`, fails. A ping that works proves less than it seems; `ip route get` tells you which way it went.

<details class="deeper"><summary>Going deeper: why r1 answers on the "wrong" interface (the weak host model)</summary>

RFC 1122 §3.3.4.2 describes two ways a host can treat its own addresses. In the **strong host
model**, an address belongs to its interface: a packet for `192.168.3.1` is only accepted if it
arrives on `eth3`. In the **weak host model**, an address belongs to the whole machine: a packet for
any of its addresses is accepted on any interface.

In this lab Linux behaves like the weak
model: `r1`, which runs FRR on Linux, happily answered on `eth1` for its `eth3` address.

You can see where Linux keeps that knowledge: besides the `main` table that `ip route` prints, the
kernel has a `local` table, `ip route show table local`, with one `local` route per address the
machine owns. A packet whose destination matches a local route is "for
me", whatever the ingress interface.

The weak model makes multi-homed hosts forgiving, but it also means a reachable address doesn't
prove its interface is up. Monitoring that pings a router's interface address can stay green while
that interface is down, as long as some other path reaches the router.

</details>

**Task 2.** Bring `h1`'s `eth2` up, give it `192.168.3.10/24`, and ping `r1` out of it:

```bash on:h1
ip link set eth2 up
ip addr add 192.168.3.10/24 dev eth2
ip -br addr show eth2
ip route
ping -c2 -W1 -I eth2 192.168.3.1
```

```text
eth2@if7308      UP             192.168.3.10/24 fe80::a8c1:abff:fe99:cd92/64 
default via 192.168.1.1 dev eth1 
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.8 
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10 
192.168.3.0/24 dev eth2 proto kernel scope link src 192.168.3.10 
```

**Task 3.** `r1`'s loopback, `10.255.0.1`, is reached through the default route on `eth1` today. Send it over the new link instead, with a host route (a `/32` matches exactly one address), and check the kernel's choice:

```bash on:h1
ip route get 10.255.0.1
ip route add 10.255.0.1/32 via 192.168.3.1
ip route get 10.255.0.1
traceroute -n -q1 -w1 10.255.0.1
```

```text
10.255.0.1 via 192.168.1.1 dev eth1 src 192.168.1.10 uid 0 
    cache 
10.255.0.1 via 192.168.3.1 dev eth2 src 192.168.3.10 uid 0 
    cache 
traceroute to 10.255.0.1 (10.255.0.1), 30 hops max, 60 byte packets
 1  10.255.0.1  0.033 ms
```

### What happened

`ip link set eth2 up` turned the interface on and the virtual cable came up (`LOWER_UP`). Adding the address made the kernel add the connected route `192.168.3.0/24 dev eth2` by itself, which is what made `-I eth2` work.

Your `/32` route then beat the default route for one destination because the kernel always picks the **longest matching prefix**: 32 bits of match beats 0. Notice the source address changed too: packets leaving `eth2` carry `192.168.3.10`. None of this survives a restart of the lab; `/pyite-init.sh` would have to contain these lines.

<details class="deeper"><summary>Going deeper: the words in an ip route line</summary>

Every route line is a set of keyword-value pairs; the ones you'll meet across the course:

| Word | Means | Examples |
|---|---|---|
| `via` | the next-hop router; absent for a connected route | `via 192.168.3.1` |
| `dev` | the egress interface | `dev eth2` |
| `proto` | who installed the route | `kernel` (from an address), `static` or `boot` (by hand), `dhcp`, and on routers `bgp`, `ospf`, `isis` |
| `scope` | how far the destination is | `link` (on this wire), `global` (via a router), `host` (this machine) |
| `src` | the source address the kernel uses for packets it originates on this route | `src 192.168.3.10` |
| `metric` | the tie-breaker when two routes have the same prefix: lower wins | `metric 100` |

`ip route add` without `proto` records the route as `boot` (ip-route(8)), and ip route leaves
`boot` out of its output, which is why your `/32` shows only `via` and `dev`.

The **source address** rule is
the one that surprises people: for traffic the host starts itself, Linux uses the route's `src` if
it has one, otherwise the primary address of the egress interface. That's why the same `h1` sends
from `192.168.1.10` to `h2` and from `192.168.3.10` to `10.255.0.1`, and why a server's reply to a
multi-homed host can arrive from an address the client didn't expect.

</details>

> **Think about it:** You added a route to `h1` only. How did `r1`'s replies find their way back to `192.168.3.10`?

```quiz
question: "You added 10.255.0.1/32 via 192.168.3.1 on h1. Why does it win over the default route?"
choices:
  - text: "The longest matching prefix wins: /32 is more specific than the default's /0"
    correct: true
    why: "ip route get 10.255.0.1 shows the kernel picking the host route via eth2."
  - text: "Newer routes win"
    why: "Order of adding doesn't matter; specificity does."
  - text: "eth2 is faster"
    why: "The kernel doesn't compare speeds; it compares prefix lengths."
```

```quiz
question: "Before Task 2, ping 192.168.3.1 from h1 got replies with eth2 down. Why?"
choices:
  - text: "h1 used its default route via eth1, and r1 answers for any address it owns on whatever interface the request arrives"
    correct: true
    why: "A working ping proves less than it seems; ping -I eth2 showed the link itself was down."
  - text: "eth2 was secretly up"
    why: "ip -br link showed it DOWN; the reply came over eth1."
  - text: "r1 forwarded the ping to its own eth3"
    why: "r1 doesn't forward to itself; it answers addresses it owns directly."
```

## Summary

- The ip command works on one object at a time: links, addresses, routes or neighbors. A verb such as show, add or set follows the object.
- Check a connectivity problem from the bottom up: is the interface up, does it have the right address, is there a route, and does the neighbor answer ARP?
- Changes made with ip take effect at once and last only until the machine restarts.
- The ss command lists sockets. A server's socket waits in the listening state, and each live connection is a separate socket in the established state. You used it to find the port of the iperf3 server.
- You brought an interface up and gave it an address, and the kernel then added the connected route by itself.
- The longest matching prefix wins, so your host route beat the default route for one destination.
- A working ping proves less than it seems, because it may have taken another path. Asking the kernel which route it would use shows the way it went.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Object | What an ip command works on: links, addresses, routes or neighbors | One command, several objects |
| Socket | An endpoint the kernel tracks by protocol, address and port | Sockets and ss |
| Listening socket | A server's socket while it waits for connections | Sockets and ss |
| Established socket | A socket that belongs to a live connection | Sockets and ss |
| Loopback | An interface that only talks to the machine itself | Part 1 — Reading the host's network state |
| Default route | The route for anything that no more specific route matches | Part 1 — Reading the host's network state |
| Neighbor cache | The kernel's table of which MAC address belongs to which IP address on a link | One command, several objects |
| Host route | A /32 route, which matches exactly one address | Part 3 — Changing things: up, address, route |
| Longest matching prefix | The rule the kernel uses to pick a route: the most specific match wins | Part 3 — Changing things: up, address, route |
| Weak host model | An address belongs to the whole machine, so it answers on any interface | Part 3 — Changing things: up, address, route |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-linux-network-commands
```

## Security lens

- Every `LISTEN` line in `ss` is a door; a service listening on `0.0.0.0` or `*` answers on every interface, including ones you didn't mean to expose.
- Anyone who is root on a host can add a route and quietly send one destination's traffic somewhere else, as Task 3 did, with no change to any router.
- Notice it: `ss -lntup` for unexpected listeners, `ip route` and `ip route get` for unexpected routes.
- Stop it: bind services to the one address they need (for example `127.0.0.1` for local-only), and keep root for administrators.

## Further consideration

1. Why does Linux add the connected route for you when you add an address, but never add a default route on its own?
2. The first ping to `192.168.3.1` worked with `eth2` down. In a real outage, how could that mislead you, and what would you run to avoid it?

## Reference

- [FRR documentation, About](https://docs.frrouting.org/en/latest/about.html): FRR supports GNU/Linux and BSD (Introduction)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html), [ip-address(8)](https://man7.org/linux/man-pages/man8/ip-address.8.html), [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html), [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): objects, verbs and output fields (Parts 1 and 3)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): socket states and options (Part 2)
- [RFC 1812 §5.2.4.3](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.4.3): longest-prefix match (Part 3)
- [RFC 1122 §3.3.4.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.4.2): strong and weak host models (Part 3 fold)
- [Linux `ip-sysctl` documentation, neighbor settings](https://docs.kernel.org/networking/ip-sysctl.html): `base_reachable_time_ms`, `delay_first_probe_time`, `ucast_solicit`, `mcast_solicit` (neighbor fold)
- [RFC 9293 §3.3.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.3.2): the TCP connection states (ss fold)
- [include/net/tcp.h, `TCP_TIMEWAIT_LEN`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h): TIME-WAIT lasts 60 seconds (`ss` fold)
- [net/core/neighbour.c, `neigh_rand_reach_time()`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/core/neighbour.c): `REACHABLE` lasts a random 0.5–1.5 × `base_reachable_time_ms` (neighbor fold)
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): `retrans_time_ms`, `delay_first_probe_time` and the other ARP timers (neighbor fold)
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html) and [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): the options used across the course
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html), DESCRIPTION and AUTHOR: similar to netstat with more TCP and state information; written by Alexey Kuznetsov; part of iproute2 (Introduction)
- [netstat(8)](https://man7.org/linux/man-pages/man8/netstat.8.html), NOTES: "mostly obsolete", replaced by `ss` and `ip route` (Concepts)
- [sock_diag(7)](https://man7.org/linux/man-pages/man7/sock_diag.7.html): the two queue values for listening sockets (pending connections, backlog) and for established sockets (data in the incoming queue) (`ss` fold)
- [Linux sysctl net documentation](https://docs.kernel.org/admin-guide/sysctl/net.html): `fb_tunnels_only_for_init_net` and the fallback tunnel devices (Part 1)
- [ip-address(8)](https://man7.org/linux/man-pages/man8/ip-address.8.html): scope and the valid_lft default of forever (Part 1)
