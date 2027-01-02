# Sockets and the four numbers

## Introduction

**What this lab is about.** The Transmission Control Protocol (TCP) gives two programs a reliable
stream of bytes between two hosts; the `tcp-primer` lesson tells its full story. This lab starts with
the first thing TCP must do before any of that.

**The problem.** The Internet Protocol (IP) gets a packet to the right host, and stops there. But
one host runs many programs at once: a web server, a chat service, a Secure Shell (SSH) daemon, a
browser with several tabs. Something has to hand each arriving segment to the right program, and to
the right conversation inside it. That job is called **demultiplexing**, and it is TCP's first job.

**Where it came from.** The need for agreed numbers is older than TCP. In March 1972 Vint
Cerf and Jon Postel, at the University of California, Los Angeles, asked every site on the network of the
day to report the numbers its services used, so that a catalog could be published ([Request for Comments (RFC)
322](https://www.rfc-editor.org/rfc/rfc322.html)). Two months later Postel proposed that a "czar" hand
out official numbers, and wondered whether it should be him ([RFC
349](https://www.rfc-editor.org/rfc/rfc349.html)). In his list, Telnet got 1 and file transfer got 3.

**Where it's used today.** That catalog still exists: the Internet Assigned Numbers Authority (IANA)
is the authority for assigning service names and port numbers (RFC 6335 §1).
Every TCP service you use sits on one of them: the web's Hypertext Transfer Protocol (HTTP) on 80 (RFC 9112 §9), SSH on 22 (RFC 4253
§4.1), and the Border Gateway Protocol (BGP) between routers on 179 (RFC 4271 §3).

**Where this lab fits.** This is the first hands-on lab of the TCP module, and the first of four in
the connections series. You start a service, connect to it and read the connection in `ss`. The
next labs keep the same connection: `tcp-connections-handshake` captures how it opened,
`tcp-connections-closing` how it ends, and `tcp-connections-syn-cookies` keeps a server answering
through a flood of half-open ones.

## Before you start

- `basics-packets`: the layers of a packet, Internet Protocol (IP) addresses, and how ports let one address offer many
  services.
- The Transmission Control Protocol (TCP) basics lesson, for the overview: this lab goes deeper into its section on ports.

The routers only forward packets and slow the Wide Area Network (WAN) link down. Everything the
Transmission Control Protocol (TCP) does here happens on the two Linux hosts. You read it with `ss`,
the socket statistics tool.

## Scenario

An office PC (`client`) uses a web and chat server (`server`) in a data center. Between them is a
slow WAN link, `r1`–`r2`: 10 Mbit/s and 20 ms each way. The web server already
runs. The chat service hasn't been started yet. You'll start it, connect to it, and see how TCP
keeps track of one conversation.

| Node | Role | Address |
|---|---|---|
| `client` | office PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24`, eth2 `10.0.1.0/31` → r2 |
| `r2` | data center router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | web (port 80) and chat (port 7000) server | `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### Why TCP needs sockets and ports

**The answer: ports.** Every TCP header starts with two 16-bit **port numbers** (0–65535): a
**source port** and a **destination port** (Request for Comments (RFC) 9293 §3.1). A service waits
on a fixed port that clients know in advance:

| Range | Name | Example |
|---|---|---|
| 0–1023 | well-known ports | Hypertext Transfer Protocol (HTTP) on 80, SSH on 22 |
| 1024–49151 | registered ports | our chat service on 7000 |

The client's end needs a port too. When a program opens an outgoing connection, the operating
system picks an unused **ephemeral port** for it. On Linux the default range is 32768–60999, set by
`net.ipv4.ip_local_port_range`.

Fixed ports only help if everyone agrees on them. The Introduction tells how the first list of
official numbers came about.

<details class="deeper"><summary>Going deeper: port ranges, and how Linux picks a client port</summary>

The Internet Assigned Numbers Authority (IANA) splits the 16-bit space three ways (RFC 6335 §6):
system ports 0–1023, user (registered) ports 1024–49151, and dynamic ports 49152–65535, which it also
calls ephemeral. RFC 6056 says that range is meant for ephemeral ports, but advises algorithms to
use the largest range possible. Linux uses 32768–60999, which gives 28,232 ports. Windows has used 49152–65535 since Vista and Server 2008. On
Linux, binding a port below 1024 needs root or the `CAP_NET_BIND_SERVICE` capability
(`net.ipv4.ip_unprivileged_port_start`).

The client's port isn't simply "the next free one". A predictable port helps an off-path attacker
forge segments, because the port is one of the numbers they'd have to guess.

RFC 6056 describes
port randomization algorithms, and Linux uses Algorithm 4, "double-hash". A keyed hash of the
addresses and destination port, plus a perturbation table, picks a starting point. From there the
kernel walks forward two ports at a time until it finds a port whose 4-tuple is free. After each
success it nudges the table by a random amount. Current kernels also try even ports first for
`connect()` and odd ports first for `bind()` to port 0, so the two kinds of user don't exhaust each
other. The same client port can be in use towards two different
servers at once, because the 4-tuples still differ.

</details>

### The 4-tuple and the Transmission Control Block

**The gist.** Ports alone aren't enough. Two browser tabs can both talk to the same web server on
port 80. What tells their conversations apart is the full set of four numbers, called the
**4-tuple** (RFC 9293 §3.3.1). Together they name one TCP connection uniquely:

- **Source IP address** and **Source port**
- **Destination IP address** and **Destination port**

All four numbers together form the lookup key. So one server listening on `192.168.2.10:7000` can
serve thousands of connections at once, even hundreds from the *same* client IP. Each one just needs
a different client ephemeral port.

Inside the kernel, each connection has its own **socket**. Behind each socket is a **Transmission
Control Block (TCB)**, the record TCP keeps for that one conversation. It stores:

- the 4-tuple;
- the connection state (`LISTEN`, `ESTAB` for established, `TIME-WAIT`, and so on);
- sequence and acknowledgment numbers;
- send and receive buffers, and timers.

<details class="deeper"><summary>Going deeper: what a TCB holds, and how Linux looks it up</summary>

RFC 9293 §3.3.1 names the variables every TCB keeps. On the send side: `SND.UNA` (oldest byte not yet
acknowledged), `SND.NXT` (next byte to send), `SND.WND` (the peer's window) and `ISS` (the initial
send sequence number, the initial sequence number (ISN) this side picked). On the receive side: `RCV.NXT` (next byte expected), `RCV.WND` (our window)
and `IRS` (the peer's ISN). Every rule in later labs is arithmetic on these numbers: what's in
flight, what's acknowledged, what fits the window. In Linux the TCB is `struct tcp_sock`, and `ss -ti`
prints much of it: `rtt`, `cwnd`, `bytes_acked`, `unacked` and more.

Linux keeps two hash tables. The **established table** is keyed by the full 4-tuple. It holds every
socket that has a peer: ESTAB, the closing states, and TIME-WAIT sockets (as a much smaller
`inet_timewait_sock`). It also holds half-open entries (`SYN-RECV`): a synchronize (SYN) segment
has arrived, but the handshake isn't finished yet.

The **listening table** is keyed by local address and port. An arriving segment is looked up in the established table first;
only on a miss does the kernel try the listeners. If several listeners match (one bound to
`192.168.2.10:7000`, one to `0.0.0.0:7000`), the most specific address wins. With the
`SO_REUSEPORT` option, several processes can each own a listener on the same port, and the kernel
spreads new connections across them by a hash of the 4-tuple.

</details>

```mermaid
flowchart TD
  P["Arriving IP + TCP segment<br/>(src IP:port, dst 192.168.2.10:7000)"] --> H["Kernel hashes 4-tuple"]
  H --> E{"Matches an ESTAB<br/>socket TCB?"}
  E -- yes --> D["Deliver to connected<br/>socket's Recv-Q"]
  E -- no --> L{"Matches a LISTEN<br/>socket on port 7000?"}
  L -- yes --> Q["Hand to listening socket<br/>(new handshake)"]
  L -- no --> R["Reply with TCP RST"]
```

The card plays that lookup for three SYNs that reach `server`, each with a different 4-tuple. A SYN
(synchronize) is the first segment of a new connection.

```show
title: The kernel finds the socket by four numbers
text: Step through three SYNs that reach server, each with a different 4-tuple, and the socket each one lands in.
simplifies: Three arrivals from one run, read from ss on server and tcpdump on client; the handshakes' other packets are left out.
scene:
  type: table
  from: "tcp-connections-sockets, ss -tn on server and tcpdump on client (throwaway run, Dec 19)"
  refs: {"arriving at server": {lands in: "server: sockets"}}
tables:
  "server: sockets":
    columns: [socket, local, remote, state]
    rows:
      - [listener, "0.0.0.0:7000", "0.0.0.0:*", LISTEN]
  "arriving at server":
    columns: [segment, from, to, lands in]
    rows: []
simulate:
  - caption: A SYN arrives from 192.168.1.10 port 50060 for port 7000. No connected socket has that 4-tuple, but the listener on port 7000 matches.
    tables: {"arriving at server": {set: [[SYN 1, "192.168.1.10:50060", "192.168.2.10:7000", listener]]}}
  - caption: The handshake completes and the kernel makes a new socket with all four numbers. From now on, segments of this conversation land there.
    tables: {"server: sockets": {set: [[conn 50060, "192.168.2.10:7000", "192.168.1.10:50060", ESTAB]]}}
    mark: {"server: sockets": {conn 50060: ok}}
  - caption: A second SYN from the same client, port 43866. Only the client's port differs, so it is a new conversation, and the listener takes it too.
    tables:
      "arriving at server": {set: [[SYN 2, "192.168.1.10:43866", "192.168.2.10:7000", listener]]}
      "server: sockets": {set: [[conn 43866, "192.168.2.10:7000", "192.168.1.10:43866", ESTAB]]}
    mark: {"server: sockets": {conn 43866: ok}}
  - caption: A SYN for port 7001. Nothing is connected or listening there, so server's kernel answers with a reset (RST), and curl exits with code 7, connection refused.
    tables: {"arriving at server": {set: [[SYN 3, "192.168.1.10:58034", "192.168.2.10:7001", "refused (RST)"]]}}
    mark: {"arriving at server": {SYN 3: bad}}
```

**One word, two meanings.** In the original TCP specification of 1981, a socket is just an address
plus a port, and a pair of sockets names a connection ([RFC 793
§1.5](https://www.rfc-editor.org/rfc/rfc793.html#section-1.5)). To a programmer, a socket is the
object a program opens, reads and writes. That second meaning comes from the programming interface
that the Linux manual page traces to the 4.2 release of the Berkeley Software Distribution (BSD), a
version of Unix ([socket(2)](https://man7.org/linux/man-pages/man2/socket.2.html)). This lab uses the second
meaning, and says 4-tuple for the first.

### Listening sockets versus connected sockets

A server doesn't talk to clients on the socket it listens on. TCP works in two stages:

1. **Listening socket (`LISTEN`):** the application calls `bind()` and `listen()` on a local IP
   and port (here `0.0.0.0`, meaning any local IPv4 address, and port `7000`). It also gives a
   **backlog** size. The peer address and port are wildcards (`0.0.0.0:*`), because no peer is
   attached yet.
2. **Connected socket (`ESTAB`):** when a client completes the three-way handshake (the three
   segments that open a connection, which the next lab takes apart), the kernel
   creates a brand-new socket with all four numbers of that client's 4-tuple. It puts the socket in
   the listener's **accept queue**. When the application calls `accept()`, it receives that new
   socket for reading and writing. The listening socket stays in `LISTEN`, waiting for the next
   caller.

<details class="deeper"><summary>Going deeper: the backlog, `somaxconn` and a full accept queue</summary>

A listener on Linux really has two queues. The **SYN queue** holds half-open connections: a SYN has
arrived and the SYN-ACK has gone out, but the final ACK hasn't come back (`ss` shows them as
`SYN-RECV`). The **accept queue** holds connections whose handshake is complete and which wait for
`accept()`. The `backlog` passed to `listen()` sizes the accept queue, capped by
`net.core.somaxconn` (4096 since Linux 5.4, 128 before).

`socat` asks for 5, which is why `ss` shows
`Send-Q 5`. The kernel also compares the number of half-open entries with that same backlog to
decide when the SYN queue is full. `net.ipv4.tcp_max_syn_backlog` is an extra limit. The
SYN-flood lab (`tcp-connections-syn-cookies`) explores it.

When the accept queue is full and another handshake completes, Linux by default **drops the final
ACK** instead of refusing (`net.ipv4.tcp_abort_on_overflow = 0`). The client believes it is
connected. The server resends its SYN-ACK, and if the application catches up, the connection
recovers.

The only sign is a counter: `nstat -az TcpExtListenOverflows` climbs (the kernel's Simple Network Management Protocol (SNMP) counter
documentation says it also counts a new SYN dropped because the accept queue is full). `ss -ltn` also shows
`Recv-Q` one above `Send-Q`, because the kernel's test is "more than the backlog". Setting
`tcp_abort_on_overflow = 1` answers with a reset (RST) instead. That fails fast, but turns a short
burst into visible errors.

</details>

```show
title: A finished handshake waits in the accept queue
text: Simulated. Step through a connection being queued on the listener and then accepted.
tables:
  "server: ss -ltn (listener)":
    columns: [port, Recv-Q, Send-Q]
    rows:
      - ["7000", "0", "5"]
simulate:
  - caption: client completes the three-way handshake with server's listening socket on port 7000.
    send:
      - {path: [client, r1, r2, server], label: SYN, color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: SYN-ACK, color: "#1c7ed6", at: 2.1}
      - {path: [client, r1, r2, server], label: ACK, color: "#1c7ed6", at: 4.2}
  - caption: The kernel builds a connected socket with all four numbers and puts it on the listener's accept queue. Until the application calls accept(), the listener's Recv-Q counts it, out of a backlog of 5.
    ports: {server:eth1: {text: 1 waiting accept, tone: warn}}
    tables: {"server: ss -ltn (listener)": {set: [["7000", "1", "5"]]}}
  - caption: socat calls accept() and receives the new socket. The listener's queue is empty again, and it keeps listening for the next caller.
    ports: {server:eth1: {text: accepted, tone: ok}}
    tables: {"server: ss -ltn (listener)": {set: [["7000", "0", "5"]]}}
```

### Reading `ss` output

`ss` reads the kernel's socket table directly, over netlink. Every column matters. Two of them,
`Recv-Q` and `Send-Q`, mean different things on a listening socket and on a connection:

| Column | On a `LISTEN` socket | On an `ESTAB` socket |
|---|---|---|
| `State` | `LISTEN` (waiting for incoming connections) | `ESTAB` (active, full-duplex data transfer) |
| `Recv-Q` | Current number of completed connections waiting for `accept()` | Bytes received by TCP that the application has not read yet |
| `Send-Q` | Maximum accept-queue backlog the application requested | Bytes written by the application that are unsent or unacknowledged |
| `Local Address:Port` | Bound IP (`0.0.0.0` = all interfaces) and listening port | This host's IP and port for this connection |
| `Peer Address:Port` | `0.0.0.0:*` (any remote host and port) | The remote host's IP and port |

```show
title: Recv-Q grows when the application stops reading
text: Step through ss on server while a test program holds 3,000 unread bytes, and after it reads them.
simplifies: A small Python listener on port 7002 that waits 8 seconds before reading; client sends it 1,000 and then 2,000 bytes. The ss header lines are kept, the other sockets are cut.
scene: {type: terminal, host: server, prompt: "#", from: "tcp-connections-sockets, ss on server, Python test listener (throwaway run, Dec 19)"}
simulate:
  - caption: TCP on server has received and acknowledged all 3,000 bytes, but the program hasn't read any. On an ESTAB socket, Recv-Q counts exactly those bytes.
    run:
      cmd: "ss -tn sport = :7002"
      out: |
        State Recv-Q Send-Q Local Address:Port Peer Address:Port
        ESTAB 3000   0       192.168.2.10:7002 192.168.1.10:41600
      hl: {"3000": warn}
  - caption: A Recv-Q that stays high points at a slow application, not the network. Nothing was lost, and client isn't waiting on any ACK, so its Send-Q is 0.
    run: {hl: {"   0  ": ok}}
  - caption: The program wakes and reads. It got all 3,000 bytes in one read, and Recv-Q is back to 0.
    run:
      cmd: "ss -tn sport = :7002; cat /tmp/srv.out"
      out: |
        State Recv-Q Send-Q Local Address:Port Peer Address:Port
        ESTAB 0      0       192.168.2.10:7002 192.168.1.10:41600
        read 3000
      hl: {"ESTAB 0": ok, "read 3000": info}
```

For the broader overview of TCP's byte stream, sequence numbers and windows, see `tcp-primer`.

## A conversation needs a name

Think of a company switchboard. Two phone numbers aren't enough to tell two calls apart; the
extension at each end is. Ports are the extensions. A server starts with one **listening socket** on
port 7000; each client that connects gets a new socket of its own with all four numbers filled in,
while the listening socket stays open for the next caller.

```mermaid
flowchart TD
  L["listening socket<br/>port 7000"] -->|accepts| A["connection<br/>client port 48234"]
  L -->|accepts| B["connection<br/>client port 48240"]
```

**Task 1.** Start the chat service on `server`. `socat` listens on port 7000 and sends back whatever
it receives. Two options matter: `reuseaddr` lets it rebind at once, even if old sockets linger in
`TIME-WAIT`, and `fork` starts a handler process for each accepted connection.

<details class="deeper"><summary>Going deeper: what <code>reuseaddr</code> really allows</summary>

`reuseaddr` sets the `SO_REUSEADDR` socket option before `bind()`. Without it, Linux refuses to bind
a listening port while any socket still uses that local port, including TIME-WAIT leftovers from
the last run. You'd see `Address already in use` for up to 60 seconds after restarting the
service. With it, Linux allows the bind as long as no other socket is *listening* on the same
address and port. It does not let two programs listen on one port at once; that needs
`SO_REUSEPORT`.

Windows gives `SO_REUSEADDR` a much looser meaning: it lets a socket forcibly bind
to a port another socket is using, and Microsoft's own guidance calls that "socket hijacking" and
tells servers to use `SO_EXCLUSIVEADDRUSE` instead.

</details>

```bash on:server
setsid nohup socat TCP4-LISTEN:7000,reuseaddr,fork EXEC:cat >/dev/null 2>&1 </dev/null &
ss -ltn
```

```text
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
LISTEN 0      4096      127.0.0.11:38703      0.0.0.0:*
LISTEN 0      5            0.0.0.0:7000       0.0.0.0:*
LISTEN 0      5            0.0.0.0:80         0.0.0.0:*
LISTEN 0      4096               *:5201             *:*
LISTEN 0      5                  *:22               *:*
LISTEN 0      5                  *:443              *:*
```

The lines to read are `7000`, your chat service, and `80`, the web server. The rest belong to the
lab (`ss -ltnp` names each process):

- `5201` is `iperf3`;
- `22` and `443` are small `socat` listeners every lab host opens, so filter tests have a target;
- `127.0.0.11` is the container runtime's internal name server.

In `ss -ltn`, `-l` shows only listening sockets, `-t` selects TCP, and `-n` prints numeric ports
instead of service names. Both `80` and `7000` bind `0.0.0.0` (all IPv4 addresses on `server`), and
their `Peer Address:Port` is `0.0.0.0:*`. Notice two numbers:

- `Recv-Q = 0`: no finished connections are waiting for `accept()`.
- `Send-Q = 5`: the listen backlog limit. Keep that `5` in mind; it comes back in the SYN-flood lab
  (`tcp-connections-syn-cookies`).

```show
title: One listener, one socket per conversation
text: Step through ss on server as two clients' connections arrive. Watch the sockets, not the packets.
simplifies: The lab's other listeners (80, 5201, 22, 443) and the ss header lines are cut.
scene:
  - {type: terminal, host: server, prompt: "#", from: "tcp-connections-sockets Tasks 1-2 and a second connect, ss on server (throwaway run, Dec 19)"}
  - type: table
tables:
  "server: sockets on port 7000":
    columns: [socket, local, remote, state]
    rows:
      - [listener, "0.0.0.0:7000", "0.0.0.0:*", LISTEN]
simulate:
  - caption: socat listens on port 7000. Its peer is 0.0.0.0:*, because no one is attached yet, and its Send-Q of 5 is the listen backlog.
    run:
      cmd: "ss -ltn sport = :7000"
      out: "LISTEN 0      5            0.0.0.0:7000      0.0.0.0:*"
      hl: {"0.0.0.0:*": info}
  - caption: client connects. The kernel makes a new socket for this conversation, named by both ends' addresses and ports. client chose only its own port, 50060.
    run:
      cmd: ss -tn
      out: "ESTAB 0      0       192.168.2.10:7000 192.168.1.10:50060"
      hl: {"192.168.1.10:50060": ok}
    tables: {"server: sockets on port 7000": {set: [[conn 1, "192.168.2.10:7000", "192.168.1.10:50060", ESTAB]]}}
  - caption: A second connection from the same client gets a second socket. Only the client's port differs.
    run:
      cmd: ss -tn
      out: |
        ESTAB 0      0       192.168.2.10:7000 192.168.1.10:43866
        ESTAB 0      0       192.168.2.10:7000 192.168.1.10:50060
      hl: {"192.168.1.10:43866": ok}
    tables: {"server: sockets on port 7000": {set: [[conn 2, "192.168.2.10:7000", "192.168.1.10:43866", ESTAB]]}}
  - caption: The listener is untouched, still waiting for the next caller.
    run:
      cmd: "ss -ltn sport = :7000"
      out: "LISTEN 0      5            0.0.0.0:7000      0.0.0.0:*"
      hl: {"LISTEN": info}
```

**Predict:** `client` is about to connect. Which of the four numbers does `client` get to choose?

**Task 2.** Connect from `client` and keep the connection open for an hour:

```bash on:client
setsid nohup socat TCP:192.168.2.10:7000 EXEC:'sleep 3600' >/dev/null 2>&1 </dev/null &
sleep 1; ss -tn
```

```bash on:server
ss -tn
```

```vendors
ios-xe:
  cmd: show tcp brief numeric
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-s3.html
junos:
  cmd: show system connections
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-system-connections.html
sros:
  cmd: show system connections
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0070-HTML/7750_SR_OS_System_Basics_Guide/system-CLI-Show-CLI.html
```

### What happened

Both ends show one `ESTAB` (established) line with the same four numbers, mirrored:

```text
client:  192.168.1.10:48234   192.168.2.10:7000
server:  192.168.2.10:7000    192.168.1.10:48234
```

`client` chose only one of the four numbers: its own source port. It took it from its ephemeral
range (32768–60999 on Linux), using the randomized search described in the Concepts fold. The route
to `192.168.2.10` fixed its source IP. The service fixed the destination IP and port.

Both `Recv-Q` and `Send-Q` are `0`, because neither side has unread or unacknowledged bytes. Connect
a second time and only the client's ephemeral port changes. That creates a second `ESTAB` socket,
while `ss -ltn` on `server` still shows the original listener, untouched.

**Where the four numbers travel.** No packet carries a "4-tuple" field. The two ports are the first
32 bits of the TCP header. The two addresses are in the IPv4 header in front of it (RFC 9293 §3.1).
Here are the ports in `client`'s first segment, using the sample port `48234` from above. That first
segment is the synchronize (SYN) segment that opened this connection:

```figure
type: header
title: TCP header of client's SYN to the chat service
note: "Layout from RFC 9293 §3.1; ports from the sample ss output."
fields:
  - {name: Source Port, bits: 16, value: 48234, highlight: true, about: "the ephemeral port client's kernel picked"}
  - {name: Destination Port, bits: 16, value: 7000, highlight: true, about: "the chat service's listening port"}
  - {name: Sequence Number, bits: 32, about: "client's initial sequence number"}
  - {name: Acknowledgment Number, bits: 32, about: "ignored: the ACK bit is clear in a first SYN"}
  - {name: Data Offset, short: DOff, bits: 4, about: "header length in 32-bit words"}
  - {name: Reserved, short: Rsv, bits: 4}
  - {name: Control bits, bits: 8, value: SYN, about: "CWR ECE URG ACK PSH RST SYN FIN"}
  - {name: Window, bits: 16}
  - {name: Checksum, bits: 16, about: "covers the header, the data and the pseudo-header below"}
  - {name: Urgent Pointer, bits: 16}
  - {name: Options, bytes: var, about: "MSS, window scale and others in a SYN"}
```

The reply from `server` carries the same two ports swapped: source `7000`, destination `48234`. That mirror image is exactly what `ss -tn` printed on the two hosts.

The addresses aren't in the TCP header, yet TCP still protects them. Its checksum is computed over
a 12-byte **pseudo-header** that is never sent (RFC 9293 §3.1). The pseudo-header holds the IPv4
source and destination addresses, a zero byte, the protocol number (`6` for TCP) and the TCP length.
It is put in front of the segment only to compute the sum.

The sender must compute the checksum, and
the receiver must check it. So a segment that reaches the wrong host, or whose address was changed
on the way, fails the check and is dropped. That happens even though nothing in the TCP header
itself was touched.

```figure
type: header
title: IPv4 pseudo-header client's TCP checksum covers
note: "Layout from RFC 9293 §3.1 (Figure 2). Never transmitted; used only to compute the checksum."
fields:
  - {name: Source Address, bits: 32, value: 192.168.1.10}
  - {name: Destination Address, bits: 32, value: 192.168.2.10}
  - {name: zero, bits: 8, value: 0}
  - {name: Protocol, short: PTCL, bits: 8, value: 6, about: "TCP's protocol number, from the IPv4 header"}
  - {name: TCP Length, bits: 16, about: "TCP header plus data, in bytes"}
```

This is why a Network Address Translation (NAT) device that rewrites an address or a port has to
fix the TCP checksum, as well as the IPv4 header checksum (RFC 3022 §4.1). It is also why a TCP
connection can't survive an address change. Segments from the host's new address match no 4-tuple
at the far end, so its old connections have to be opened again.

```quiz
question: "client opens a second chat connection to `192.168.2.10:7000` while the first stays open. What is different about the second connection's 4-tuple?"
choices:
  - text: "Only client's source port"
    correct: true
    why: "The addresses and server port are fixed by the route and the service; client's kernel picks a new ephemeral port, and that alone makes a new, unique 4-tuple."
  - text: "server's port, which moves to a free one so the two don't clash"
    why: "Both connections use destination port 7000. They don't clash because the client's port differs."
  - text: "Nothing; both conversations share one socket"
    why: "Each connection gets its own socket with its own buffers and sequence numbers. Sharing would mix the two byte streams."
```

```quiz
question: "On `server`, `ss -ltn` shows the port 7000 listener with `Send-Q 5`. What is that 5?"
choices:
  - text: "Five bytes waiting to be sent"
    why: "On an ESTAB socket Send-Q counts unacknowledged bytes, but a LISTEN socket sends no data; there it shows the backlog."
  - text: "The accept-queue backlog the application asked for"
    correct: true
    why: "On a LISTEN socket, Send-Q is the maximum number of finished connections that may wait for accept(), and Recv-Q is how many wait now."
  - text: "Five clients currently connected"
    why: "Connected clients each have their own ESTAB socket; the listener doesn't count them."
```

```quiz
question: "A segment reaches `server` for destination port 7000 with a 4-tuple that matches no ESTAB socket, and it is not a SYN. What does the kernel do?"
choices:
  - text: "Delivers it to the listening socket, which starts a new connection"
    why: "A listener only starts a connection from a SYN. Data for an unknown connection can't be joined halfway."
  - text: "Answers with a RST: there is no such connection"
    correct: true
    why: "Without a matching TCB the segment belongs to nothing, so TCP resets it, for example after a server reboot forgot its connections."
  - text: "Delivers it to whichever ESTAB socket has the same client address"
    why: "The lookup needs all four numbers. Matching on the address alone would mix up two conversations from the same PC."
```

## Summary

- IP delivers a packet to the right host. TCP hands each segment to the right program and the right
  conversation, using the port numbers in its header.
- The source and destination addresses and ports together name one connection. One server port can
  therefore serve many clients, and several connections from the same client.
- A listening socket only waits for callers. For each finished handshake the kernel makes a new connected
  socket with all four numbers.
- You started a chat service, connected to it, and saw the same four numbers mirrored on both hosts. The
  client chose only its own source port.
- In ss output, the two queue columns change meaning with the state. On a listener they show the
  connections waiting to be accepted and the backlog; on a connection they show unread and unacknowledged
  bytes.
- A segment that matches no connection and no listener is answered with a reset.
- TCP's checksum also covers the IP addresses. So address translation has to fix the checksum, and a
  connection can't survive a change of address.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Demultiplexing | Handing each arriving segment to the right program and conversation | Why TCP needs sockets and ports |
| Port | A 16-bit number in the TCP header, one for the source and one for the destination | Why TCP needs sockets and ports |
| Ephemeral port | The unused port the operating system picks for a client's end of a connection | Why TCP needs sockets and ports |
| 4-tuple | Source address, source port, destination address and destination port, which name one connection | The 4-tuple and the Transmission Control Block |
| Socket | The kernel object for one listener or one connection; here, not the 1981 meaning of address plus port | The 4-tuple and the Transmission Control Block |
| Transmission Control Block (TCB) | The record TCP keeps for one conversation: 4-tuple, state, numbers, buffers and timers | The 4-tuple and the Transmission Control Block |
| Listening socket | A socket with no peer that waits for new callers on a local address and port | Listening sockets versus connected sockets |
| Accept queue | Finished connections waiting for the application to accept them | Listening sockets versus connected sockets |
| Backlog | The size the application asks for its accept queue | Listening sockets versus connected sockets |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tcp-connections-sockets
```

Then go on with **Next lab ▶**.

## Security lens

- Every listening socket is a door. An attacker scans for them by sending a connection request to
  each port and seeing which ones answer.
- Notice it: `ss -ltn` lists your own open doors; anything you don't recognize shouldn't be there.
- Stop it: run only the services you need, and listen on one address (`TCP4-LISTEN:7000,bind=192.168.2.10`)
  rather than `0.0.0.0` when a service is meant for one network.

## Further consideration

1. A proxy opens a new connection to the same server for every user request. Only one of the four
   numbers can change. How many connections can it hold open at once, and what could you change to
   allow more?
2. Why does each accepted connection get its own socket, rather than the server answering everyone
   from the listening one?

## Reference

- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.1): TCP header format, source and destination ports; the checksum and its 12-byte IPv4 pseudo-header (Figure 2), MUST-2 and MUST-3
- [RFC 9293 §3.3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.3.1): connections identified by a pair of sockets (4-tuple) and the TCB
- [RFC 3022 §4.1, §4.2](https://www.rfc-editor.org/rfc/rfc3022.html#section-4.1): NAT must update the TCP/UDP checksum because it covers the pseudo-header
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): listing sockets, `Recv-Q`/`Send-Q`, and states
- [socat(1)](https://linux.die.net/man/1/socat): `TCP4-LISTEN` and `TCP` addresses
- [RFC 6335 §1, §6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6): IANA as the authority for service names and port numbers (Introduction); port number ranges
- [RFC 6056](https://www.rfc-editor.org/rfc/rfc6056.html): transport-protocol port randomization; the advice to use the largest range possible, and Algorithm 4
- [Linux SNMP counters](https://docs.kernel.org/networking/snmp_counter.html): TcpExtListenOverflows
- [Linux net/ipv4/tcp_minisocks.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_minisocks.c?h=v6.8): listen_overflow, which by default leaves the request in place with no reset
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `ip_local_port_range`, `tcp_abort_on_overflow`, `tcp_max_syn_backlog`
- [listen(2)](https://man7.org/linux/man-pages/man2/listen.2.html): the backlog and `somaxconn`
- [socket(7)](https://man7.org/linux/man-pages/man7/socket.7.html): `SO_REUSEADDR` and `SO_REUSEPORT`
- [Microsoft KB 929851](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/default-dynamic-port-range-tcpip-chang): Windows' dynamic port range 49152–65535 since Vista and Server 2008
- [Linux `net/ipv4/inet_hashtables.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/inet_hashtables.c?h=v6.8): RFC 6056 Algorithm 4 (double-hash) port selection, even ports for `connect()`
- [Linux `net/ipv4/inet_connection_sock.c`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/inet_connection_sock.c?h=v6.8): odd ports first for `bind()` to port 0
- [Linux `include/net/sock.h`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/sock.h?h=v6.8) and [`include/net/inet_connection_sock.h`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/inet_connection_sock.h?h=v6.8): accept queue full when above the backlog, SYN queue full when at it
- [Microsoft: Using SO_REUSEADDR and SO_EXCLUSIVEADDRUSE](https://learn.microsoft.com/en-us/windows/win32/winsock/using-so-reuseaddr-and-so-exclusiveaddruse): Windows `SO_REUSEADDR` semantics and port hijacking
- V. Cerf and J. Postel, ["Well Known Socket Numbers" (RFC 322)](https://www.rfc-editor.org/rfc/rfc322.html), March 1972: the call for a catalog of well-known numbers (Introduction)
- J. Postel, ["Proposed Standard Socket Numbers" (RFC 349)](https://www.rfc-editor.org/rfc/rfc349.html), May 1972: a central assigner, and a list of assignments (Introduction)
- [RFC 793](https://www.rfc-editor.org/rfc/rfc793.html), September 1981: §1.5, a socket as address plus port, and a pair of sockets as a connection
- [socket(2)](https://man7.org/linux/man-pages/man2/socket.2.html): the HISTORY section lists 4.2BSD as the socket call's origin
- [RFC 9112 §9](https://www.rfc-editor.org/rfc/rfc9112.html#section-9): HTTP's default TCP port 80; [RFC 4253 §4.1](https://www.rfc-editor.org/rfc/rfc4253.html#section-4.1): SSH on TCP port 22; [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): BGP listens on TCP port 179 (Introduction)
