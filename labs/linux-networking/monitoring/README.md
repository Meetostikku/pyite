# Watching a host's network

## Introduction

**What it is.** Every Linux server can already tell you a lot about its own traffic, with no monitoring
product installed: which conversations it holds right now, what each layer of the kernel counted, and the packets
themselves. This lab reads all three, with `ss`, `nstat` and `tcpdump`, to answer the questions people actually
bring to a server's administrator: why is a check red, and who is connected?

**Where it came from.** The socket tool this lab uses most, ss, was written by Alexey Kuznetsov (ss(8), AUTHOR), whose name `hostnet-primer` mentions too. The manual of netstat now calls that tool
"mostly obsolete" and names ss as its replacement
([netstat(8)](https://man7.org/linux/man-pages/man8/netstat.8.html)). It also lists the text files under /proc that
netstat reads. The kernel has a purpose-built way as well for programs to ask about sockets
([sock_diag(7)](https://man7.org/linux/man-pages/man7/sock_diag.7.html)).

**Where this lab fits.** This lab comes after the `hostnet-firewall-*` series and keeps its nftables input chain
from `hostnet-firewall-nftables` on `srv1`. `hostnet-linux-stack` then opens the kernel underneath these
counters, and `hostnet-troubleshooting` uses the same tools on tickets.

## Before you start

- `basics-linux-network-commands`: `ip`, `ss`, sockets and Transmission Control Protocol (TCP) states.
- `basics-linux-tcpdump`: running a capture and reading its lines.
- `hostnet-firewall-nftables`: the input chain, `policy drop`, connection tracking, and `/etc/nftables.conf`.

## Scenario

`srv1` is the office server. It offers three services, each on its own port:

- the office web page on port 80;
- a status page on port 8443, for the monitoring agent;
- the accounts database on port 5432 (here a stand-in that echoes back what it is sent).

Its firewall is the nftables input chain from `hostnet-firewall-nftables`: drop everything that isn't named.

Three things on the local area network (LAN) talk to it. `app1`, the accounts application, keeps connections
open to the database, with a short keepalive line on each every 20 seconds. It also sends its log lines to `srv1`
by syslog, the standard way to ship log lines to another host.

`ws1` runs a monitoring agent that fetches both of `srv1`'s web pages, then waits 10 seconds,
over and over.

Two questions are waiting for you. The agent's dashboard has shown the status page red since the firewall
went in. And the database team asks who exactly is connected to their port. You answer both from `srv1`
itself, with the tools every Linux server already has.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the server you watch: nginx on 80 and 8443, the database on 5432, nftables | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13) | monitoring workstation: `monitor-agent.service` fetches ports 80 and 8443 every 10 s | `eth1` `192.168.1.20/24` |
| `app1` | Linux (Debian 13) | accounts application: `accounts-app@1` and `@2` hold database connections, `accounts-syslog` sends log lines | `eth1` `192.168.1.30/24` |
| `sw1` | Linux bridge | the LAN switch | — |

> **What's real here.** `srv1`, `ws1` and `app1` are containers on the PYITE virtual machine, and they share
> its one Linux kernel (the module primer explains this). Each still has its own interfaces, sockets, firewall
> and counters, so every command in this lab behaves and prints as it would on a real server.
>
> Three things are stand-ins:
>
> - **The "database"** is `socat`, a small tool that accepts connections on port 5432 and echoes back what it is
>   sent. To `ss` and `tcpdump` it looks like any server, but it is not a real database program.
> - **The "accounts application" and the "monitoring agent"** are short shell loops (`nc` and `curl` in systemd
>   services) that send the traffic described in the table.
> - **The links** are virtual Ethernet (`veth`) pairs with a Linux bridge as the switch. There is no cable to fail,
>   so the interface error columns stay at zero.
>
> Counters here start when `srv1` starts, which for a container is its "boot". The animated cards marked
> **Simulated** draw one example step by step; their **Live** mode shows the lab's real packets.

## Concepts for this lab

### Sockets: the kernel's list of conversations

A program never touches the network directly. It asks the kernel for a **socket**, an endpoint the kernel
keeps on its behalf, and reads and writes through it. Think of the kernel as a switchboard and each socket as
one line on it.

A server program opens a **listening** socket: "give me anything that arrives for port 80". For every client
that connects, the kernel then creates a second, **connected** socket just for that conversation.
`basics-linux-network-commands` shows this with `ss`.

TCP names each connection by four numbers: local address, local port,
remote address, remote port. On the server's side the local port is always the same (5432 for the database).
So two connections from one client differ only in the client's port, which the client's kernel picks for each
new connection.

The User Datagram Protocol (UDP) has no connections. A UDP socket only says "deliver datagrams for this port
to me". So it has no peer, and `ss` shows its state as `UNCONN` (unconnected).

That bareness is deliberate. UDP's specification sets out to let programs send messages to each other with a
minimum of protocol, and says that anyone who needs ordered, reliable delivery should use TCP
([Request for Comments (RFC) 768](https://www.rfc-editor.org/rfc/rfc768.html)). The sender gets speed and
simplicity. The price is that nobody keeps score: if a datagram goes missing, neither end is told. You will watch
that price being paid in Part 2.

<details class="deeper"><summary>Going deeper: who wrote UDP's specification</summary>

The specification that asks for a minimum of protocol is Jon Postel's, from 1980
([RFC 768](https://www.rfc-editor.org/rfc/rfc768.html)).

</details>

`ss` (socket statistics) reads the kernel's list of sockets (ss(8)). It does the job of an older tool, netstat,
which you will still meet in old notes and scripts (the Introduction says more about both).

The tool can also filter the list, which is what makes it useful on a busy server. Read this table as a set of
questions rather than letters to memorize: each row narrows thousands of lines to the few you care about.

| You want | Option or filter |
|---|---|
| TCP only, UDP only, numbers instead of names | `-t`, `-u`, `-n` |
| listening sockets too (`-a`), or only them (`-l`) | `-a`, `-l` |
| the program that owns each socket | `-p` |
| TCP's internal numbers per connection (round-trip time, bytes sent) | `-i` |
| one state | `state established`, `state syn-sent`, `state listening` |
| one port, on this side or the far side | `'( sport = :5432 )'`, `'( dport = :443 )'` |

### Counters: what the kernel counted

Every layer of the kernel counts what it did, like a clerk keeping a tally, and nothing has to be switched on
first. Two places matter here.

Each **interface** counts the packets and bytes it received and sent. It also counts errors and drops at the
driver and its queue. `ip -s link` shows these (`-s` is "more statistics" in ip(8)).

Each **protocol** counts what happened to the packets that got past the interface. How many did the Internet
Protocol (IP) deliver to TCP or UDP? How many UDP datagrams found no socket? How many Internet Control Message
Protocol (ICMP) errors went out? The kernel publishes these protocol counters in two files, `/proc/net/snmp`
and `/proc/net/netstat`.

The counter names come from standard lists called management information bases (MIBs). A MIB is the list of
values a network management tool can read from a device with the Simple Network Management Protocol (SNMP).
For example, `udpNoPorts` is defined in Request for Comments (RFC) 4113, and `tcpOutRsts` in RFC 4022.

**Why count, and why so little detail?** The people who wrote the standard list in RFC 1213 had a tight
budget. Every object, meaning every value on the list, had to be essential for managing faults or configuration.
And they agreed not to burden the critical parts of the code: the guideline was one counter per critical section
per layer ([RFC 1213 §5](https://www.rfc-editor.org/rfc/rfc1213.html#section-5)).

<details class="deeper"><summary>Going deeper: the size of the MIB</summary>

For the first version, MIB-I, the authors tried to limit the number of objects to about 100
to make it easier for vendors to fully instrument their software. The limit was raised for the second version, the
one RFC 1213 describes ([RFC 1213 §5](https://www.rfc-editor.org/rfc/rfc1213.html#section-5)).

</details>

That budget explains what you'll see in this lab. Adding one to a number is so cheap that the counters can
always be on, so the evidence exists before you know you need it. But a number doesn't remember who or when. A
counter can tell you that 20 datagrams were refused, never who sent them. For that you need the next tool.

`nstat` prints the protocol counters one per line, with the protocol in front of the name: `UdpNoPorts`,
`TcpOutRsts` (nstat(8)). By default it shows only what changed since the last time you ran it. That is
usually your question: "what moved in the last ten seconds?". The options you use here:

| Option | What it does (nstat(8)) |
|---|---|
| `-a` | the totals since `srv1` started, not the change |
| `-n` | print nothing, only remember the current values for next time |
| `-z` | also show counters that are zero (they are hidden by default) |
| names after the options | show only those counters |

### Captures: the packets themselves

Counters tell you how many; a capture tells you which. `tcpdump` (`basics-linux-tcpdump`) shows each packet
that crosses an interface. A filter, written in the pcap-filter(7) language, picks the ones you want: `udp`,
`tcp port 8443`, `src host 192.168.1.20 and src port 80`.

**Why a filter language?** Tcpdump is a user program, so every packet it shows must first be copied out of the
kernel. On a busy network, copying everything and throwing most of it away would swamp the machine doing the
watching. The Berkeley Software Distribution (BSD) Packet Filter is the better way. Tcpdump translates your filter
into a tiny program and hands it to the kernel, which runs it on each packet *before* any copying. Its authors'
summary: "filtering packets early and in place pays off"
([McCanne and Jacobson, 1993](https://www.tcpdump.org/papers/bpf-usenix93.pdf)). Linux's version is derived from
theirs ([kernel documentation](https://www.kernel.org/doc/html/latest/networking/filter.html)).

<details class="deeper"><summary>Going deeper: where the packet filter came from</summary>

Steven McCanne and Van Jacobson of Lawrence Berkeley Laboratory described the BSD Packet
Filter in 1992. The paper is dated December 1992 and was presented in January 1993
([McCanne and Jacobson, 1993](https://www.tcpdump.org/papers/bpf-usenix93.pdf)).

</details>

So a good filter does more than tidy the screen: it decides how much work the server does for you. The cost is
that whatever you filter out is gone. If the interesting packet is the ICMP error and you asked only for UDP,
the capture will look like silence.

On a server, capture on the interface the traffic arrives on (`-i eth1`), and add two options:

- `-n`: no name lookups. Looking up names would send traffic of its own into your capture.
- `-l`: print each line at once. Without it, output can be lost when `timeout` stops the capture.

In this lab they are written together, as `-lni eth1`.

### Three ways a packet gets no service

A request to a server can fail in three ways, and each leaves a different trace on the wire. A reset (RST) is
a TCP segment with the RST flag set, which means "no such connection here":

| What happened at the server | What the server sends | What the client sees |
|---|---|---|
| a firewall **dropped** it | nothing | it sends again, then times out |
| TCP, and nothing **listens** on that port | a reset (RST) segment, RFC 9293 §3.10.7.1 | "Connection refused" at once |
| UDP, and nothing listens on that port | an ICMP "port unreachable", RFC 792 | usually nothing: most senders don't wait for an answer |

Telling these apart is most of server-side network monitoring. Silence points at a filter on the path.
A reset or an ICMP error proves the packet arrived and the host's own network code (its "stack") said no.

**Why do TCP and UDP say no in different ways?** TCP has a message of its own for it, the reset. UDP has none,
so IP's error messenger has to speak for it. The rules for internet hosts ask for a port unreachable message in
just this case: when the transport protocol can't hand the datagram to anyone and "has no protocol mechanism to
inform the sender" ([RFC 1122 §3.2.2.1](https://www.rfc-editor.org/rfc/rfc1122.html#page-40)).

Those rules say a host *should* send it, not that it must. And ICMP itself makes no promise of delivery: it
gives feedback about problems, but doesn't make IP reliable
([RFC 792](https://www.rfc-editor.org/rfc/rfc792.html)). So read the evidence in one direction only. An ICMP error
is good proof that nobody was listening. Its absence proves nothing.

## Part 1 — Who is connected: sockets with ss

### The idea

The database team asks a simple question: "who is connected to us right now?". The database's own logs might
say, if it logs connections, if you can read them, and if they are current. The kernel always knows, because
every connection is a socket it keeps. Asking the kernel is faster and doesn't depend on the application.

### How it works

A TCP connection opens with a three-way handshake, three segments:

1. The client sends a synchronize (SYN) segment: "I'd like to talk".
2. The server answers SYN-ACK: an acknowledgment (ACK) of the client's SYN, with its own SYN.
3. The client's ACK completes it. From now on both kernels keep a connected socket for it.

Why three, when the first two already carry a question and an answer? Networks can deliver a segment late. An old
SYN from a connection long gone might arrive, and the server alone can't tell it from a new one. The third
segment is the client confirming "yes, I meant that one". The specification calls preventing such old duplicates
from causing confusion the principal reason for the three-way handshake
([RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5)).

The handshake costs one round trip before any data flows. For you as the observer there is a bonus: an established
socket is evidence that packets got through in both directions.

`ss -tuna` lists every socket: `-t` TCP, `-u` UDP, `-n` numbers instead of names, `-a` listening sockets
as well as connected ones. On a server that is already a long list; on a busy one, thousands of lines. So you
narrow it in two ways:

- A **state filter**: `state established` keeps only connections that finished their handshake (TCP's
  `ESTABLISHED` state, RFC 9293 §3.3.2).
- An **expression**: `'( sport = :5432 )'` keeps only sockets whose source port, the port on *this* side, is
  5432. The quotes stop the shell from reading the parentheses itself, and the spaces inside them are required
  (ss(8), the filter section).

With a state filter, `ss` leaves out its `State` column, since every line has the same one. Each remaining
line is one connection: `Local Address:Port` is `srv1`'s side, `Peer Address:Port` the client's. Count the
lines per peer address and you have the answer, without asking the database anything.

```show
title: "A client connects, and ss gets a line"
text: "Simulated: one database connection from app1. Live mode shows the real keepalive lines on srv1–sw1, one per connection every 20 seconds."
live: {link: "srv1:eth1", filter: "tcp port 5432", label: "TCP :5432", color: "#e8590c"}
tables:
  "srv1: ss -tn (port 5432)":
    columns: [socket, state, peer]
    rows:
      - [listener, LISTEN, "*"]
simplifies: "The two connections are drawn one after the other; really they opened when app1's services started. The keepalive lines are left out."
simulate:
  - caption: "The database listens on port 5432. ss shows one LISTEN socket and no connections; the * in the peer column means it will take a client from anywhere."
  - caption: "app1 sends a SYN from a port its kernel picked, here 34774. srv1's kernel finds the listener and answers SYN-ACK."
    send:
      - {path: [app1, sw1, srv1], label: "SYN :5432", color: "#1c7ed6"}
      - {path: [srv1, sw1, app1], label: "SYN-ACK", color: "#1c7ed6", at: 1.4}
  - caption: "app1's ACK completes the handshake. srv1's kernel creates a connected socket for this one conversation."
    send:
      - {path: [app1, sw1, srv1], label: "ACK", color: "#1c7ed6"}
    tables: {"srv1: ss -tn (port 5432)": {set: [["connection 1", ESTAB, "192.168.1.30:34774"]]}}
  - caption: "app1 opens a second connection the same way, from a new port, 34776. Same peer address, a second line: only app1's port tells the two apart."
    send:
      - {path: [app1, sw1, srv1], label: "SYN :5432", color: "#1c7ed6"}
      - {path: [srv1, sw1, app1], label: "SYN-ACK", color: "#1c7ed6", at: 1.4}
      - {path: [app1, sw1, srv1], label: "ACK", color: "#1c7ed6", at: 2.8}
    tables: {"srv1: ss -tn (port 5432)": {set: [["connection 2", ESTAB, "192.168.1.30:34776"]]}}
  - caption: "The result: one listener and one connected line per conversation. To answer 'who is connected?', count the connected lines per peer address, which is what you do next on the real srv1."
```

**Predict.** `ss -tuna` will list the listeners you expect (80, 8443, 5432). How many connected lines do you
expect for port 5432, and how would you tell which belong to one client?

Look at everything first, then narrow it down. The same list is the **srv1's sockets** entry in **Tests**:

```bash on:srv1
ss -tuna
```

```text
Netid State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
udp   UNCONN 0      0         127.0.0.11:49722      0.0.0.0:*
tcp   LISTEN 0      511          0.0.0.0:8443       0.0.0.0:*
tcp   LISTEN 0      4096      127.0.0.11:33309      0.0.0.0:*
tcp   LISTEN 0      5            0.0.0.0:5432       0.0.0.0:*
tcp   LISTEN 0      511          0.0.0.0:80         0.0.0.0:*
tcp   ESTAB  0      0       192.168.1.10:5432  192.168.1.30:34774
tcp   ESTAB  0      0       192.168.1.10:5432  192.168.1.30:34776
```

Read it column by column:

| Column | What it says | Here |
|---|---|---|
| `Netid` | the protocol | `tcp` or `udp` |
| `State` | the socket's state | `LISTEN` waits for clients, `ESTAB` is an established connection, `UNCONN` is a UDP socket |
| `Recv-Q`, `Send-Q` | bytes queued in each direction (on a connection; see "What happened") | `0` on the connections |
| `Local Address:Port` | `srv1`'s side | `0.0.0.0:80` listens on port 80 on every address `srv1` has |
| `Peer Address:Port` | the other side | `0.0.0.0:*` on a listener means "any client"; `192.168.1.30:34774` is `app1` |

The `127.0.0.11` sockets are the container's own name-server helper; ignore them. Notice what is missing:
there is no UDP socket for port 514, although `app1` sends syslog there. You come back to that in Part 2.

Now ask only for the established connections to the database. The second command adds `-p` (process), which
names the program that owns each socket:

```bash on:srv1
ss -tn state established '( sport = :5432 )'
ss -tnp state established '( sport = :5432 )'
```

```text
Recv-Q Send-Q Local Address:Port Peer Address:Port
0      0       192.168.1.10:5432 192.168.1.30:34774
0      0       192.168.1.10:5432 192.168.1.30:34776
Recv-Q Send-Q Local Address:Port Peer Address:Port Process
0      0       192.168.1.10:5432 192.168.1.30:34774 users:(("socat",pid=227,fd=6))
0      0       192.168.1.10:5432 192.168.1.30:34776 users:(("socat",pid=229,fd=6))
```

Your client ports and process identifiers (PIDs) differ. The `Process` column reads
`users:(("socat",pid=227,fd=6))`: the program's name, its PID, and the file descriptor (`fd`), the program's
own number for that socket.

Two lines are easy to count by eye; two thousand are not. To count per client on a busy server, pipe the list
through three small tools:

```bash on:srv1
ss -tn state established '( sport = :5432 )' | awk 'NR>1 {split($4,a,":"); print a[1]}' | sort | uniq -c
```

```text
      2 192.168.1.30
```

| Piece | What it does |
|---|---|
| `awk 'NR>1 {…}'` | skips line 1 (the header) and runs the braces on every other line |
| `split($4,a,":"); print a[1]` | takes the fourth column (`Peer Address:Port`), cuts it at the `:`, and prints the part before it, the address |
| `sort` | puts equal addresses next to each other |
| `uniq -c` | collapses each run of equal lines into one, with the count in front |

So the output reads "2 lines from `192.168.1.30`".

**Task 1.** Write the address of the host connected to `srv1`'s database port and the number of connections
it holds, separated by a space, into `/root/answers/db-clients` on `srv1`. Replace `ADDRESS` and `COUNT` in
the command with your answer:

```bash on:srv1
echo "ADDRESS COUNT" > /root/answers/db-clients
```

### What happened

`srv1` holds two connections to its database port, both from `192.168.1.30` (`app1`). Each connected socket
is one line, and the four numbers on it are the connection's whole identity. Both lines share three of them
(`192.168.1.10`, `5432`, `192.168.1.30`) and differ only in the client's port. That is how one client holds
two connections at once.

`-p` named the owner of each. The stand-in database (`socat`) starts a separate process for every client, so
each connection has its own PID. With a real server that works the same way, `ss -p` maps each connection to
the process serving it, and from there to that process's logs.

`Recv-Q` and `Send-Q` are `0` on both lines. On a connection, those two numbers count bytes:

- `Recv-Q`: bytes that arrived and are waiting for `srv1`'s program to read them. If it keeps growing, the
  program isn't reading fast enough.
- `Send-Q`: bytes `srv1` sent that `app1` hasn't acknowledged yet. If it keeps growing, the network or the
  client isn't taking data (netstat(8), which describes the same two columns).

So `0` and `0` means nothing is stuck in either direction.

<details class="deeper"><summary>Going deeper: TCP's own numbers with ss -i</summary>

`ss -tni` with the same filter adds a second line per connection with TCP's internal numbers (`-i`, "internal
TCP information", ss(8)). Two you would see here: `rtt:0.03/0.016` is the smoothed round-trip time and its
variation, in milliseconds, and `bytes_received:25` is the keepalive line `app1` sent (25 bytes is one
line).

</details>

```show
title: "srv1's sockets, narrowed to the database"
text: "Step through Part 1's three ss commands on srv1: every socket, then the established ones on port 5432, then a count per client."
simplifies: "Output from this lab's run; the last command's awk program, which keeps the peer address, is shortened to … print a[1]}."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hostnet-monitoring Part 1 on srv1: ss (this lab's run)"}
simulate:
  - caption: "ss -tuna lists every TCP and UDP socket with numbers, not names. Each LISTEN line is a program waiting for clients; * in the peer column means from anywhere. The two ESTAB lines are app1's connections to the database on 5432. There is no UDP socket for port 514."
    run:
      cmd: ss -tuna
      out: |
        Netid State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
        udp   UNCONN 0      0         127.0.0.11:49722      0.0.0.0:*
        tcp   LISTEN 0      511          0.0.0.0:8443       0.0.0.0:*
        tcp   LISTEN 0      4096      127.0.0.11:33309      0.0.0.0:*
        tcp   LISTEN 0      5            0.0.0.0:5432       0.0.0.0:*
        tcp   LISTEN 0      511          0.0.0.0:80         0.0.0.0:*
        tcp   ESTAB  0      0       192.168.1.10:5432  192.168.1.30:34774
        tcp   ESTAB  0      0       192.168.1.10:5432  192.168.1.30:34776
      hl: {"0.0.0.0:5432": info, "192.168.1.30:34774": ok, "192.168.1.30:34776": ok}
  - caption: "Asking only for established connections from port 5432 leaves one line per conversation. Both come from app1, 192.168.1.30; only its port, which app1's kernel picked, tells them apart. -p names the program that owns each: socat."
    run:
      cmd: "ss -tnp state established '( sport = :5432 )'"
      out: |
        Recv-Q Send-Q Local Address:Port Peer Address:Port Process
        0      0       192.168.1.10:5432 192.168.1.30:34774 users:(("socat",pid=227,fd=6))
        0      0       192.168.1.10:5432 192.168.1.30:34776 users:(("socat",pid=229,fd=6))
      hl: {"34774": ok, "34776": ok, "socat": info}
  - caption: "awk keeps the peer address of each line, sort and uniq -c count them: two connections from one client. On a busy server the same pipe answers 'who is connected, and how much?'."
    run:
      cmd: "ss -tn state established '( sport = :5432 )' | awk '…print a[1]}' | sort | uniq -c"
      out: "      2 192.168.1.30"
      hl: {"2 192.168.1.30": ok}
```

### Watch it in the Experiments tab

A closed connection doesn't always leave the list at once. TCP keeps one side of it for a while in a state called
TIME-WAIT, so that delayed segments from the old connection can't disturb a new one that happens to use the same
addresses and ports ([RFC 9293 §3.3.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.3.2)). It looks like
a leak the first time you see hundreds of them on a busy server. Usually it is just TCP being careful.

In the **Viewer**'s **Experiments** tab, each **▶ Run** opens connections from `ws1` to `srv1`'s web server, port
80, as its own unit on `ws1`, `pyite-conns`. It holds them eight seconds, then closes them. The chart shows
`srv1`'s `ESTAB` and `TIME-WAIT` sockets each second.

Run it with `srv1` closing first and pin the run, then with `ws1` closing first. Which host keeps the closed
connections in `TIME-WAIT` each time? The state diagram in RFC 9293 §3.3.2 (Figure 5) shows which side passes
through it.

```quiz
question: "On srv1, ss -tn state established '( sport = :5432 )' shows four lines, all with peer 192.168.1.30 and four different peer ports. What does that tell you?"
choices:
  - text: "app1 holds four separate TCP connections to the database"
    correct: true
    why: "A connection is identified by both addresses and both ports; four client ports mean four connections from the same host."
  - text: "app1 opened one connection and retransmitted it four times"
    why: "A retransmission reuses the same ports; it would never show up as a new line."
  - text: "Four hosts behind app1 are connected"
    why: "ss sees only what arrives at srv1: one peer address. Hosts behind a NAT would look like this, but nothing here says there are any."
```

```quiz
question: "Why does `ss -tuna` list no UDP socket with a peer address, even for a busy syslog server?"
choices:
  - text: "UDP has no connections, so a UDP socket only names its own port"
    correct: true
    why: "A UDP socket accepts datagrams from anyone; there is no handshake and so no peer to record."
  - text: "ss hides UDP peers unless you add -p"
    why: "-p adds the owning program; it doesn't change which addresses are shown."
  - text: "UDP sockets close after every datagram"
    why: "A listening UDP socket stays open and receives datagram after datagram; it simply has no peer."
```

## Part 2 — What the kernel counted: ip -s link and nstat

### The idea

`ss` shows what exists now. Counters show what happened, including to packets that never reached a program.
A datagram that arrives for a port nobody listens on leaves no socket behind, and nothing in any application
log. But the kernel counted it twice: once when UDP found no socket, and once when it sent an error back.

### How it works

Follow a packet up through `srv1`'s stack, from the wire to a program, and note where it is counted. Each
row is one floor of the building; a packet climbs until something stops it:

| Layer | Counter | Moves when |
|---|---|---|
| interface `eth1` | `RX packets`, `errors`, `dropped` (`ip -s link`) | a frame arrives, is damaged, or is dropped by the driver or queue |
| IP | `IpInReceives`, `IpInDelivers` | a packet reaches IP; IP hands it to TCP, UDP or ICMP |
| UDP | `UdpInDatagrams`, `UdpNoPorts` | a datagram reaches a socket; a datagram finds no socket for its port |
| ICMP | `IcmpOutDestUnreachs` | the kernel sends a "destination unreachable" message |
| TCP | `TcpPassiveOpens`, `TcpOutRsts` | a listener accepts a handshake; the kernel sends a reset |

Why keep separate counts at every floor? Because a fault shows up as a *difference* between two of them. If a
packet is counted on one floor and not on the next, it stopped between the two. A single total at the top would
tell you that something is missing, but not where to look. (This is the lesson's reasoning.)

Two columns on the lowest floor are easy to mix up. An error means the frame itself was bad. A drop means it was
received but not processed, for example because the host lacked resources or didn't support the protocol
([kernel interface statistics](https://docs.kernel.org/networking/statistics.html)). In the lesson's rule of thumb,
errors send you to the cable; drops send you to the host.

**A datagram for a closed port.** RFC 4113 defines `udpNoPorts` as "received UDP datagrams" with no
application at the destination port. For each one, the kernel answers the sender with an ICMP message: type 3
("destination unreachable"), code 3 ("port unreachable"), as RFC 792 describes. It counts that message in
`IcmpOutDestUnreachs`. The interface counts the frame as one more received packet, and its error and drop
counters don't move: the frame arrived perfectly; it was the host that had no use for it.

**A firewall drop** is different again. `srv1`'s input chain runs after IP has received the packet and before
IP delivers it to TCP or UDP. So a packet the chain drops counts in `IpInReceives` but never in
`IpInDelivers`, and in nothing above. RFC 1213 defines `ipInDelivers` as datagrams "successfully delivered to
IP user-protocols", that is, to TCP, UDP or ICMP. The gap between the two counters is a rough "dropped on the
way in" number. The precise number is in the firewall itself, which you read in Part 3.

```show
title: "A syslog datagram for a port nobody listens on"
text: "Simulated: one of app1's log lines. Live mode shows the real datagrams and srv1's answers on srv1–sw1, every 5 seconds."
live: {link: "srv1:eth1", filter: "udp port 514 or icmp", color: "#e8590c"}
tables:
  "srv1: counters":
    columns: [counter, change]
    rows:
      - [RX packets (eth1), "0"]
      - [UdpNoPorts, "0"]
      - [IcmpOutDestUnreachs, "0"]
simplifies: "One log line, with each counter's change shown from zero. ARP and the other traffic srv1 receives at the same time are left out."
simulate:
  - caption: "app1 sends a log line to srv1, UDP port 514. srv1's firewall allows udp dport 514, so the datagram reaches UDP."
    send:
      - {path: [app1, sw1, srv1], label: "UDP :514 syslog", color: "#e8590c"}
    tables: {"srv1: counters": {set: [[RX packets (eth1), "+1"]]}}
  - caption: "UDP looks for a socket bound to port 514 and finds none. It counts the datagram as UdpNoPorts and throws it away."
    tables: {"srv1: counters": {set: [[UdpNoPorts, "+1"]]}}
  - caption: "srv1 tells the sender: ICMP destination unreachable, port unreachable, carrying the start of the datagram it refused."
    send:
      - {path: [srv1, sw1, app1], label: "ICMP port unreachable", color: "#c92a2a"}
    tables: {"srv1: counters": {set: [[IcmpOutDestUnreachs, "+1"]]}}
  - caption: "app1's program never reads an answer, so it doesn't notice. Five seconds later it sends the next line, and the same happens."
    send:
      - {path: [app1, sw1, srv1], label: "UDP :514 syslog", color: "#e8590c"}
  - caption: "The outcome: every log line is lost, and no program on either host logs a word about it. Only srv1's counters and a capture on its interface show it, which is where you look next."
```

**Predict.** Over 15 seconds, which of `srv1`'s counters will move by about three, and which won't move at all?

Start with the interface, then the protocol counters since `srv1` started. The **srv1's interface counters**
and **srv1's protocol counters that moved** entries in **Tests** show the same. `nstat -a` followed by names
prints only those counters, as totals:

```bash on:srv1
ip -s link show dev eth1
nstat -a IpInReceives IpInDelivers UdpInDatagrams UdpNoPorts IcmpOutDestUnreachs TcpPassiveOpens TcpOutRsts
```

```text
117384: eth1@if117383: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
    link/ether aa:c1:ab:bf:e6:35 brd ff:ff:ff:ff:ff:ff link-netnsid 1
    RX:  bytes packets errors dropped  missed   mcast
         12097     152      0       0       0       0
    TX:  bytes packets errors dropped carrier collsns
          6988      78      0       0       0       0
#kernel
IpInReceives                    105                0.0
IpInDelivers                    82                 0.0
IcmpOutDestUnreachs             20                 0.0
TcpPassiveOpens                 9                  0.0
TcpOutRsts                      4                  0.0
UdpNoPorts                      20                 0.0
```

How to read it:

- **`ip -s link`**: the first two lines are the interface itself: it is `UP`, its maximum transmission unit (MTU) is
  1500 bytes, and `link/ether` is its Media Access Control (MAC) address. The `RX`
  (received) and `TX` (transmitted) blocks each have a header line and a value line: 152 packets
  (12097 bytes) in, 78 out, and every error, drop and collision column at `0`. `eth1@if117383` says `eth1` is
  one end of a `veth` pair.
- **`nstat`**: after the `#kernel` header, one counter per line: its name, then its value. Ignore the third
  column (`0.0`) for this lab.

`UdpInDatagrams` is missing: `nstat` leaves out counters that are zero unless you add `-z`. So since `srv1`
started, not one datagram reached a UDP socket, and 20 found none. IP received 105 packets and delivered 82.

Totals since start mix old and new. To see what happens *now*, measure a fixed window: remember the current
values (`nstat -n`), wait 15 seconds (`sleep 15`), and print what moved (`nstat`). The `grep -v` hides lines
that start with `Ip6`, `TcpExt` or `IpExt` (`-v` keeps the lines that *don't* match; each `-e` adds a
pattern), so only the IPv4, ICMP, TCP and UDP counters are left:

```bash on:srv1
nstat -n; sleep 15; nstat | grep -v -e '^Ip6' -e '^TcpExt' -e '^IpExt'
```

```text
#kernel
IpInReceives                    16                 0.0
IpInDelivers                    13                 0.0
IpOutRequests                   9                  0.0
IpOutTransmits                  9                  0.0
IcmpOutMsgs                     3                  0.0
IcmpOutDestUnreachs             3                  0.0
IcmpMsgOutType3                 3                  0.0
TcpPassiveOpens                 1                  0.0
TcpInSegs                       10                 0.0
TcpOutSegs                      6                  0.0
UdpNoPorts                      3                  0.0
```

Besides the three `UdpNoPorts`, this window shows the counters that move with them: IP sent 9 packets
(`IpOutRequests`): 3 ICMP messages (`IcmpOutMsgs`) and 6 TCP segments (`TcpOutSegs`). TCP also took in 10
segments (`TcpInSegs`) on the connections that do work. 10 TCP segments plus 3 UDP datagrams are the 13
packets IP delivered.

`nstat` reads the same numbers the kernel publishes in `/proc/net/snmp`. That file has one header line and one
value line per protocol. `grep -A1 '^Udp:'` prints every line that starts with `Udp:` plus the one line after
each match:

```bash on:srv1
grep -A1 '^Udp:' /proc/net/snmp
```

```text
Udp: InDatagrams NoPorts InErrors OutDatagrams RcvbufErrors SndbufErrors InCsumErrors IgnoredMulti MemErrors
Udp: 0 23 0 0 0 0 0 0 0
UdpLite: InDatagrams NoPorts InErrors OutDatagrams RcvbufErrors SndbufErrors InCsumErrors IgnoredMulti MemErrors
```

Line up the names with the numbers: `InDatagrams` is 0 and `NoPorts` is 23 (three more than before, as time
has passed). The third line is only the "one line after" the value line: the header of the next protocol,
UDP-Lite, which you can ignore.

The counters say *that* datagrams arrive for a closed port, not *which* port or from whom. A capture says that.
Watch 12 seconds of UDP and ICMP on `eth1` (`timeout 12` stops `tcpdump` after 12 seconds):

```bash on:srv1
timeout 12 tcpdump -lni eth1 'udp or icmp'
```

```text
17:06:12.076339 IP 192.168.1.30.50319 > 192.168.1.10.514: SYSLOG local0.info, length: 28
17:06:12.076370 IP 192.168.1.10 > 192.168.1.30: ICMP 192.168.1.10 udp port 514 unreachable, length 64
17:06:17.078523 IP 192.168.1.30.33138 > 192.168.1.10.514: SYSLOG local0.info, length: 28
17:06:17.078568 IP 192.168.1.10 > 192.168.1.30: ICMP 192.168.1.10 udp port 514 unreachable, length 64
17:06:22.082363 IP 192.168.1.30.41878 > 192.168.1.10.514: SYSLOG local0.info, length: 28
17:06:22.082444 IP 192.168.1.10 > 192.168.1.30: ICMP 192.168.1.10 udp port 514 unreachable, length 64
```

The lines come in pairs. Read the first line of a pair left to right:

| Piece | Meaning |
|---|---|
| `17:06:12.076339` | the time the packet crossed `eth1` |
| `IP 192.168.1.30.50319 > 192.168.1.10.514` | IPv4, from `app1` port 50319 to `srv1` port 514 (tcpdump puts the port after the last dot) |
| `SYSLOG local0.info, length: 28` | tcpdump recognized port 514 as syslog and decoded the message's category and importance; 28 bytes of message |

The second line, 31 microseconds later, is `srv1`'s answer to `app1`: ICMP, "udp port 514 unreachable".
The next pair comes five seconds later, from a new source port.

**Task 2.** Write the UDP port `srv1` receives datagrams for with nothing listening, and the address of the
host that sends them, separated by a space, into `/root/answers/udp-noport` on `srv1`. Replace `PORT` and
`ADDRESS` in the command with your answer:

```bash on:srv1
echo "PORT ADDRESS" > /root/answers/udp-noport
```

### What happened

Every five seconds one datagram arrives and one ICMP error leaves, and the counters agree with the capture:
three of each in 15 seconds. `UdpNoPorts` and `IcmpOutDestUnreachs` (with `IcmpMsgOutType3`, the same messages
counted by ICMP type) move together because each is the other's cause. `ip -s link` showed no errors and no
drops: from the interface's point of view everything is fine, which is why interface counters alone never
explain an application problem.

Look at the other gap too. In those 15 seconds IP received 16 packets and delivered 13. The three it didn't
deliver are not the syslog datagrams, which were delivered (to UDP, which then found no socket). They are
packets the firewall dropped, and Part 3 finds out whose.

The datagrams themselves have a story: `app1` sends
its logs to a collector that isn't there, and loses every line. Adding `-v` to the capture decodes them:
`Facility local0 (16), Severity info (6)` and `Msg: accounts: heartbeat 36`.

**How can logs vanish without a complaint?** By design, syslog is a one-way conversation: "The syslog protocol
does not provide acknowledgment of message delivery"
([RFC 5424 §4](https://www.rfc-editor.org/rfc/rfc5424.html#section-4)). That isn't carelessness. If every program
had to wait for its log collector, a full or broken collector could bring the programs themselves to a halt, and
the standard discusses that danger in §8.5. The price is the one you see here. The specification for syslog over
UDP warns that lost messages can leave an administrator unaware of a developing problem
([RFC 5426 §5.4](https://www.rfc-editor.org/rfc/rfc5426.html#section-5.4)). So someone has to check that the logs
arrive, because the protocol never will.

<details class="deeper"><summary>Going deeper: what the ICMP error carries back</summary>

RFC 792 says a "destination unreachable" message carries the internet header and the first 64 bits of the
datagram that caused it, so the sender can match the error to the socket that sent it. Linux sends more,
here the whole datagram. `tcpdump -lnvi eth1 -c 2 'udp port 514 or icmp'` shows it inside the ICMP message:

```text
17:06:27.094301 IP (tos 0xc0, ttl 64, id 45617, offset 0, flags [none], proto ICMP (1), length 84)
    192.168.1.10 > 192.168.1.30: ICMP 192.168.1.10 udp port 514 unreachable, length 64
	IP (tos 0x0, ttl 64, id 35595, offset 0, flags [DF], proto UDP (17), length 56)
    192.168.1.30.53514 > 192.168.1.10.514: SYSLOG, length: 28
```

On `app1`, `nstat` counts each one as `IcmpInDestUnreachs`. A program would only hear about it if its socket
were *connected* (bound to one peer with `connect()`): the next call then fails with `ECONNREFUSED` (udp(7)).
`app1`'s sender never reads, so the errors go unnoticed.

Sending more than the first 64 bits is allowed. The later rules for hosts ask for the original header and *at
least* the first 8 bytes after it ([RFC 1122 §3.2.2](https://www.rfc-editor.org/rfc/rfc1122.html#page-38)). Those
8 bytes are enough because port numbers sit right at the start of a UDP or TCP header.

</details>

<details class="deeper"><summary>Going deeper: when the two counters stop moving together</summary>

In this lab every refused datagram earns one ICMP error, because they arrive slowly. Linux limits how often it
sends some ICMP messages, and "destination unreachable" is among them. The default is at least 1000 milliseconds
between such messages to the same target, plus a limit on the total for the whole host
([kernel IP settings](https://docs.kernel.org/networking/ip-sysctl.html)).

So under a flood of datagrams for a closed port, expect the count of refused datagrams to climb much faster than
the count of errors sent. That isn't a contradiction or a second fault. An error reply costs work, and a host
that answered every stray packet could be kept busy by anyone. (That reason is this lesson's own; the settings page
describes the limits without explaining them.) When you want the true number of refused datagrams, trust the UDP
counter, not the ICMP one.

</details>

```show
title: "What srv1's counters say about the syslog lines"
text: "Step through Part 2's counters on srv1: the interface, the totals since start, and what moved in 15 seconds."
simplifies: "Output from this lab's run; the 15-second window is cut to the IP, ICMP, TCP and UDP lines that moved."
scene: {type: table, from: "hostnet-monitoring Part 2 on srv1: ip -s link, nstat -a, nstat over 15 s (this lab's run)"}
tables:
  "srv1: counters":
    columns: [counter, counts, since start, in 15 s]
    rows:
      - [eth1 RX packets, "frames in on eth1", "152", "-"]
      - [eth1 RX errors/dropped, "frames the link lost", "0 / 0", "-"]
      - [UdpNoPorts, "datagrams for no socket", "20", "-"]
      - [IcmpOutDestUnreachs, "'unreachable' errors sent", "20", "-"]
      - [UdpInDatagrams, "datagrams a program got", "0 (not listed)", "-"]
simulate:
  - caption: "The link is healthy: 152 frames in on eth1, no errors and no drops. So whatever is lost, the interface didn't lose it."
    mark: {"srv1: counters": {eth1 RX packets: ok, eth1 RX errors/dropped: ok}}
  - caption: "Since srv1 started, 20 datagrams found no socket (UdpNoPorts), and srv1 sent 20 'destination unreachable' errors back. Not one datagram reached a program: nstat leaves zero counters out, and UdpInDatagrams is missing."
    mark: {"srv1: counters": {eth1 RX packets: null, eth1 RX errors/dropped: null, UdpNoPorts: bad, IcmpOutDestUnreachs: warn, UdpInDatagrams: bad}}
  - caption: "nstat -n, then nstat 15 seconds later, prints only what moved. app1 sends a line every 5 seconds: 3 datagrams for no socket, and 3 errors sent back, one for each. The two counters move together."
    tables: {"srv1: counters": {set: [[UdpNoPorts, "datagrams for no socket", "20", "+3"], [IcmpOutDestUnreachs, "'unreachable' errors sent", "20", "+3"]]}}
    mark: {"srv1: counters": {UdpNoPorts: bad, IcmpOutDestUnreachs: warn}}
  - caption: "Every log line is lost at srv1's UDP layer, because nothing listens on port 514. No program logs a word about it; only these counters show it."
```

```quiz
question: "srv1's UdpNoPorts rises by one every 5 seconds, and ip -s link shows no RX errors or drops. Where is the problem?"
choices:
  - text: "On srv1: the datagrams arrive intact, but no program listens on their port"
    correct: true
    why: "UdpNoPorts counts datagrams that reached UDP and found no socket; the interface had nothing to complain about."
  - text: "On the cable or the switch, because packets are being lost"
    why: "A lost packet never reaches UDP, so it couldn't be counted in UdpNoPorts at all."
  - text: "In srv1's firewall, which drops the datagrams"
    why: "A datagram the firewall drops never reaches UDP either; srv1 would send no ICMP error for it."
```

```quiz
question: "Why did IpInReceives grow by 16 while IpInDelivers grew by only 13?"
choices:
  - text: "Three packets were received by IP and then dropped before delivery, here by srv1's input chain"
    correct: true
    why: "The input hook sits between receiving and delivering; a packet it drops counts in the first and not the second."
  - text: "Three syslog datagrams found no socket"
    why: "Those were delivered to UDP; UDP then counted them as UdpNoPorts. Delivery to the protocol happened."
  - text: "The interface dropped three frames"
    why: "A frame the interface drops never reaches IP, so it wouldn't count in IpInReceives either, and RX dropped stayed 0."
```

## Part 3 — Three faces of a lost packet: a capture on the server

### The idea

The monitoring agent says "port 8443: no answer", and the agent can't say more. From the client's side, a
firewall that drops, a server that isn't listening and a network that loses packets can all look like "it
doesn't work". From the server's side they look completely different. One capture on `srv1`'s interface, and
one counter in its firewall, tell you which it is.

### How it works

A TCP client opens a connection with a SYN and waits for SYN-ACK. What it gets back
decides what it sees:

- **Silence.** If no answer comes, the client sends the same SYN again, with the same sequence number (the
  number TCP uses to keep its bytes in order), and gives up when its own timeout runs out. `curl -m 3` stops
  after 3 seconds with exit code 28 ("operation timed out"). A firewall rule or `policy drop` makes silence on
  purpose: the sender learns nothing.
- **A reset.** If the SYN reaches a host with no socket listening on that port, the host answers at once with
  a segment with the RST and ACK flags set. RFC 9293 §3.10.7.1 says a segment that arrives for a connection in
  the CLOSED state, one that doesn't exist, makes the host send a reset. `curl` stops at once with exit code 7
  ("couldn't connect"), and `nc` prints "Connection refused".
- **An ICMP error.** For UDP, the same "nobody here" is the ICMP port unreachable from Part 2.

**Why does the client keep trying?** It can't know what silence means. The SYN may have been lost, the answer may
have been lost, or the server may be slow. Sending again is the only move that helps in all three cases. But
patience has to grow, or thousands of clients would hammer a struggling network. So the standard starts with a
one-second wait (§2.1) and doubles it after each failure (§5.5)
([RFC 6298](https://www.rfc-editor.org/rfc/rfc6298.html#section-5)). The reasons given above are the lesson's own;
the RFC states the rules, not this explanation.

**Is silence the better way to say no?** It's a trade-off. A drop tells a stranger nothing, not even that the
host exists. It also tells your own colleagues nothing, and every one of them waits for a timeout. nftables can
instead reject, which means sending an error back before discarding the packet (nft(8), the reject statement).
That is quick and honest, to friend and stranger alike. "Further consideration" returns to the choice.

nftables can show you a drop directly. A rule with the `counter` statement counts every packet and byte that
reaches it (nft(8), the counter statement). `srv1`'s chain ends with a bare `counter` rule, commented "dropped by
the policy". Every packet that got past all the accept rules passes it on the way to `policy drop`, so this
counter is the number of packets the policy dropped.

The card plays the three faces one after the other. The table fills in what a capture on `srv1`'s `eth1`
would show coming back for each.

```show
title: "Three faces of a lost packet"
text: "Simulated: the same 'no service' three ways, each with its trace on srv1's interface."
simplifies: "Each case is shown once, with one or two retries. Port 22 is only an example of a port srv1's input chain has no accept rule for."
tables:
  "what srv1's capture shows":
    columns: [case, reply]
    rows: []
simulate:
  - caption: "Dropped: app1 sends a SYN to srv1's port 22, which no accept rule names. The chain's last rule counts it, and policy drop discards it. srv1 sends nothing back."
    send:
      - {path: [app1, sw1, srv1], label: "SYN :22", color: "#e8590c", drop: "dropped by the policy"}
    tables: {"what srv1's capture shows": {set: [["dropped", "nothing"]]}}
  - caption: "app1 hears nothing, so it sends the same SYN again, and again, until its own timeout runs out. To app1 this looks exactly like a lost packet."
    send:
      - {path: [app1, sw1, srv1], label: "SYN :22 (again)", color: "#e8590c", drop: "dropped by the policy"}
  - caption: "Refused: srv1 connects to ws1's port 80, where nothing listens and nothing filters. ws1's kernel answers the SYN at once with a segment that has the RST and ACK flags set."
    send:
      - {path: [srv1, sw1, ws1], label: "SYN :80", color: "#e8590c"}
      - {path: [ws1, sw1, srv1], label: "RST, ACK", color: "#c92a2a", at: 1.4}
    tables: {"what srv1's capture shows": {set: [["refused", "RST, ACK"]]}}
  - caption: "UDP to a closed port: app1 sends a syslog datagram to UDP 514, where nothing listens. srv1 answers with ICMP port unreachable (type 3, code 3), as in Part 2."
    send:
      - {path: [app1, sw1, srv1], label: "UDP :514", color: "#e8590c"}
      - {path: [srv1, sw1, app1], label: "ICMP port unreachable", color: "#c92a2a", at: 1.4}
    tables: {"what srv1's capture shows": {set: [["UDP, closed port", "ICMP type 3 code 3"]]}}
  - caption: "Three causes, three traces. Silence means something dropped the packet on purpose or on the way; a reset or an ICMP error proves it arrived and the host said no. Next you find which face the agent's requests show."
```

**Predict.** `ss -tuna` in Part 1 showed nginx listening on `0.0.0.0:8443`. So which of the three faces do you
expect a capture of the agent's requests to show, and what will `srv1` send back?

First, what the agent and a client see. The agent's journal is the **ws1's monitoring agent** entry in
**Tests**. `journalctl -u monitor-agent` reads that service's log; `-n 4` shows the last 4 lines,
`--no-pager` prints them instead of opening a scrolling viewer, and `-o cat` shows only the messages, without
timestamps (journalctl(1)). The second line fetches the status page yourself and prints `curl`'s exit code
(`$?`):

```bash on:ws1
journalctl -u monitor-agent -n 4 --no-pager -o cat
curl -s -m3 http://192.168.1.10:8443/; echo "curl exit $?"
```

```text
port 80: ok
port 8443: no answer
port 80: ok
port 8443: no answer
curl exit 28
```

The agent alternates: port 80 works, port 8443 gets no answer. Your own `curl` agrees: exit code 28, a timeout.
Silence, not a refusal.

Now the server's side: 15 seconds of port 8443 on `srv1`. The agent tries once every 13 seconds or so: its
10-second wait plus the 3 seconds its `curl` waits for port 8443.

```bash on:srv1
timeout 15 tcpdump -lni eth1 tcp port 8443
```

```text
17:05:39.192785 IP 192.168.1.20.47444 > 192.168.1.10.8443: Flags [S], seq 902595079, win 64240, options [mss 1460,sackOK,TS val 737022446 ecr 0,nop,wscale 7], length 0
17:05:40.218261 IP 192.168.1.20.47444 > 192.168.1.10.8443: Flags [S], seq 902595079, win 64240, options [mss 1460,sackOK,TS val 737023472 ecr 0,nop,wscale 7], length 0
17:05:41.242218 IP 192.168.1.20.47444 > 192.168.1.10.8443: Flags [S], seq 902595079, win 64240, options [mss 1460,sackOK,TS val 737024496 ecr 0,nop,wscale 7], length 0
```

```show
title: "The agent's SYNs at srv1"
text: "Live on srv1–sw1: ws1's requests to port 8443. Before Task 3 they come in threes with nothing back; after it, the whole conversation."
live: {link: "srv1:eth1", filter: "tcp port 8443", label: "TCP :8443", color: "#e8590c"}
```

Each line is one TCP segment. The parts that matter here (tcpdump(1)):

| Piece | Meaning |
|---|---|
| `192.168.1.20.47444 > 192.168.1.10.8443` | from `ws1` port 47444 to `srv1` port 8443 |
| `Flags [S]` | the TCP flags: `S` is SYN (later you meet `R` for RST and `.` for ACK) |
| `seq 902595079` | the sequence number the client chose for this connection |
| `win 64240`, `options [...]` | the client's receive window and handshake options; not needed here |
| `length 0` | no data: a SYN carries none |

Three SYNs arrive, all from port `47444` with the same `seq`, about a second apart, and `srv1` never answers.
Not even with a reset, although nginx listens.

Ask the firewall. The command prints the `counter` line of the input chain, waits 13 seconds (one agent
round), and prints it again:

```bash on:srv1
nft list chain inet filter input | grep counter; sleep 13; nft list chain inet filter input | grep counter
```

```text
		counter packets 33 bytes 1980 comment "dropped by the policy"
		counter packets 36 bytes 2160 comment "dropped by the policy"
```

33 packets became 36 in one agent round: three more drops, as many as the SYNs in the capture.

For comparison, here is the refused face. `ws1` runs no web server and no firewall, so a connection from
`srv1` to `ws1`'s port 80 meets a closed port. The block runs two things at once:

- `timeout 4 tcpdump … &` starts a 4-second capture in the background (the `&`). Its filter picks only this
  conversation (to `ws1`'s port 80, and back from it), not the agent's own traffic to `srv1`'s port 80.
- `sleep 1` gives the capture a second to start; `curl` then tries `ws1`'s port 80 and prints its exit code;
  `wait` waits for the capture to finish.

The two write to the same terminal, so their lines may come in either order, and your shell may also print a
job number for the background capture:

```bash on:srv1
timeout 4 tcpdump -lni eth1 '(dst host 192.168.1.20 and dst port 80) or (src host 192.168.1.20 and src port 80)' &
sleep 1; curl -s -m3 http://192.168.1.20/; echo "curl exit $?"; wait
```

```text
curl exit 7
17:06:03.157456 IP 192.168.1.10.36610 > 192.168.1.20.80: Flags [S], seq 4260305806, win 64240, options [mss 1460,sackOK,TS val 1374646036 ecr 0,nop,wscale 7], length 0
17:06:03.157513 IP 192.168.1.20.80 > 192.168.1.10.36610: Flags [R.], seq 0, ack 4260305807, win 0, length 0
```

`curl` failed at once with exit code 7. The capture shows why: one SYN out (`Flags [S]`), and 57 microseconds
later `ws1`'s answer, `Flags [R.]`, a reset with ACK set. No retries, no waiting.

**Task 3.** Let `ws1`'s agent get the status page: allow TCP port 8443 from `ws1` (`192.168.1.20`) only, in
`/etc/nftables.conf`, and load the file. Every other source must still be dropped. The new rule goes in the
input chain with the other accept rules, before the final `counter` rule. The block does it in four steps:

| Command | What it does |
|---|---|
| `sed -i '/tcp dport 80 accept/a …'` | edits the file in place (`-i`): after the line matching `tcp dport 80 accept`, it appends (`a`) the new rule `ip saddr 192.168.1.20 tcp dport 8443 accept` |
| `nft -c -f /etc/nftables.conf && echo …` | checks the file (`-c`) without loading it; only if that succeeds (`&&`) does it print "the file is valid" |
| `nft -f /etc/nftables.conf` | loads the file (`-f`), replacing the running rules |
| `nft list chain inet filter input` | shows the input chain as the kernel now has it |

```bash on:srv1
sed -i '/tcp dport 80 accept/a ip saddr 192.168.1.20 tcp dport 8443 accept' /etc/nftables.conf
nft -c -f /etc/nftables.conf && echo "the file is valid"
nft -f /etc/nftables.conf
nft list chain inet filter input
```

```text
the file is valid
table inet filter {
	chain input {
		type filter hook input priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iif "lo" accept
		meta l4proto { icmp, ipv6-icmp } accept
		tcp dport 80 accept
		ip saddr 192.168.1.20 tcp dport 8443 accept
		ip saddr 192.168.1.30 tcp dport 5432 accept
		udp dport 514 accept
		counter packets 0 bytes 0 comment "dropped by the policy"
	}
}
```

The new rule sits right after the port 80 rule, and the counter is back at 0. nftables doesn't care about
indentation, and you may use an editor instead of `sed`. Wait for the agent's next round (`sleep 14`, a little
more than one round) and read its last two journal lines:

```bash on:ws1
sleep 14; journalctl -u monitor-agent -n 2 --no-pager -o cat
```

```text
port 80: ok
port 8443: ok
```

### What happened

The agent now reports `port 8443: ok`. Here is how the evidence led there.

The capture proved the agent's packets arrived, so the switch and cable were fine. The SYNs were identical
(same client port, same sequence number): retransmissions of one attempt, which is what a client does when it
hears nothing. A listening nginx would have answered SYN-ACK, and a closed port would have answered RST, as
`ws1` did for port 80. Silence from a host whose program listens has one usual cause: a filter on the host. The
"dropped by the policy" counter rose by three in 13 seconds, exactly the agent's three SYNs, which named the
filter.

The new rule matches before the final `counter`, so the agent's SYN is accepted and nginx answers. Later
segments of the connection pass `ct state established,related accept`, the rule that lets replies and the
rest of an accepted connection through.

`nft -c -f` parsed the whole file without loading it, so a typo couldn't have left `srv1` with a half-loaded
firewall. `nft -f` then replaced the running ruleset (the file begins with `flush ruleset`), which is why the
counter started again from 0. The established database connections survived the reload: the connection
tracking table, Netfilter's memory of each conversation, remembers them, not the ruleset.

Emptying a firewall and refilling it sounds dangerous. What if a packet arrives in between? nftables was built to
close that gap: it can replace rules in a single transaction, so the kernel goes from the old set to the new one
in one step. Avoiding such race conditions was one of the improvements over iptables
([Corbet, 2013](https://lwn.net/Articles/564095/)).

`nftables.service` is enabled and loads `/etc/nftables.conf` at boot (for this container, when `srv1`
starts), so the fix also survives a restart. A test from `app1` (`curl -m3 http://192.168.1.10:8443/`) still
times out: the rule names `ws1` only.

```quiz
question: "A capture on srv1 shows a client's SYNs to port 8443 arriving, and srv1 sends nothing back. ss shows nginx listening on 0.0.0.0:8443. What is the most likely cause?"
choices:
  - text: "srv1's own firewall drops the SYNs before they reach nginx"
    correct: true
    why: "A listener would answer SYN-ACK and a closed port RST; silence from the host with a listener points at its input chain."
  - text: "nginx is too busy to accept the connection"
    why: "The kernel, not nginx, answers the handshake for a listening socket; a full queue would show in ss and TcpExtListenDrops, not as silence for every attempt."
  - text: "The switch drops the replies"
    why: "There are no replies in the capture on srv1's own interface: srv1 never sent any."
```

```quiz
question: "curl from srv1 to ws1's port 80 fails at once with exit code 7. What did the capture show, and what does it prove?"
choices:
  - text: "A SYN out and a RST, ACK back: ws1 received the SYN and has nothing listening on port 80"
    correct: true
    why: "A reset is the host's own stack answering for a connection that doesn't exist (RFC 9293), so the path works both ways."
  - text: "A SYN out and nothing back: ws1's firewall dropped it"
    why: "A drop gives silence and a timeout (exit 28), not an immediate refusal."
  - text: "An ICMP port unreachable from ws1"
    why: "That is UDP's answer for a closed port; TCP answers with a reset."
```

## Implementation notes

- **Only the listener answers the handshake.** For a listening socket, the kernel completes the TCP handshake
  before the program calls `accept()`. This is why a busy program shows up as a growing `Recv-Q` on the `LISTEN`
  line and in `TcpExtListenDrops`, not at once as silence. Only when that queue is full does the kernel (4.10 and
  later) drop new SYNs, and then the client does see silence (netstat(8); the kernel's SNMP counter documentation).
- **SYN retransmission timing** depends on the kernel. On this lab's kernel the agent's repeated SYNs came about
  one second apart; read your own capture's timestamps rather than a rule of thumb. Current kernel documentation
  explains the even spacing: Linux sends the first few repeats at a fixed interval, four by default, and only then
  starts doubling the wait ([kernel IP settings](https://docs.kernel.org/networking/ip-sysctl.html)).
- **`nstat` keeps history** in a file (here `/tmp/.nstat.u0` for root), so two people (or two terminals) running
  `nstat` take increments from each other. `nstat -s` reads without updating it.
- **Traffic** in this lab is small: two keepalive lines every 20 seconds, one syslog datagram every 5, and the
  agent's two requests every 13 or so.

## Summary

- The kernel keeps a socket for every conversation, so asking it who is connected is faster than asking the
  application and doesn't depend on the application's logs.
- A TCP connection is named by two addresses and two ports. You used that to count the connections each client holds
  to the database port.
- UDP has no connections. Its sockets name no peer, and neither end is told when a datagram goes missing.
- Counters are always on, and each layer keeps its own. A difference between two layers shows where a packet
  stopped, but not who sent it.
- A datagram for a port nobody listens on is counted by UDP and answered with an ICMP error, while the interface
  reports nothing wrong. That is how you found the log lines that were being lost.
- A capture tells you which packets a counter counted. A filter decides how much work the capture does, and it also
  hides whatever you left out.
- A dropped packet gets silence, a TCP segment for a closed port gets a reset, and a UDP datagram for a closed port
  gets an ICMP port unreachable message.
- You tied the agent's failure to the firewall with two pieces of evidence, repeated SYNs with no answer and a rising
  drop counter. Then you allowed that one client in the firewall's file, so the fix survives a restart.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Socket | an endpoint the kernel keeps on a program's behalf | Sockets: the kernel's list of conversations |
| Listening socket | takes anything that arrives for its port | Sockets: the kernel's list of conversations |
| Connected socket | the socket the kernel creates for one conversation with one client | Sockets: the kernel's list of conversations |
| Protocol counter | the kernel's tally of what happened to packets that got past the interface | Counters: what the kernel counted |
| Management information base (MIB) | the list of values a network management tool can read from a device | Counters: what the kernel counted |
| Capture filter | the expression that picks which packets a capture shows, run in the kernel before any copying | Captures: the packets themselves |
| Reset (RST) | a TCP segment that says there is no such connection here | Three ways a packet gets no service |
| ICMP port unreachable | the answer to a UDP datagram for a port nobody listens on | Three ways a packet gets no service |
| Three-way handshake | the SYN, SYN-ACK and ACK segments that open a TCP connection | Part 1, How it works |
| TIME-WAIT | the state in which TCP keeps one side of a closed connection for a while | Part 1, Watch it in the Experiments tab |
| Interface error and drop | a frame that was bad, against a frame that was received but not processed | Part 2, How it works |
| Retransmission | the same SYN sent again, with the same port and sequence number, after no answer | Part 3, What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-monitoring
```

## Further consideration

1. `app1` has been sending its logs to a port nobody listens on, and nothing told anyone. Which counter on
   `srv1` would you alert on, and how would you tell "a client is misconfigured" from "my syslog daemon died"?
2. `policy drop` makes the agent's failure look like a network fault. Would a `reject` rule (an immediate TCP
   reset or ICMP error) for internal clients make operations easier, and what would it give away to a scanner?
3. `ss` shows connections now; a connection that opens and closes between two runs is never seen. What would you
   use to count every connection to port 5432 over a day?
4. The interface counters on a container's virtual link stayed clean all lab. On a physical server, which of
   `ip -s link`'s columns would you watch for a failing cable or a full receive queue?

## Reference

- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-t`, `-u`, `-n`, `-a`, `-p`, `-i`, state filters and `sport` expressions, and its author (Introduction, Concepts, Part 1)
- [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html) and [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `-s` statistics for an interface (Part 2)
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): increments, `-a`, `-n`, `-s`, `-z`, counter patterns (Concepts, Part 2)
- [Linux kernel: SNMP counter](https://docs.kernel.org/networking/snmp_counter.html): `IpInReceives`, `IpInDelivers`, `IcmpOutDestUnreachs`, `TcpPassiveOpens`, `TcpOutRsts`, `TcpExtListenDrops` (Part 2, Implementation notes)
- [RFC 4113](https://www.rfc-editor.org/rfc/rfc4113.html): the UDP MIB, `udpNoPorts` and `udpInErrors` (Part 2)
- [RFC 4022](https://www.rfc-editor.org/rfc/rfc4022.html): the TCP MIB, `tcpPassiveOpens`, `tcpAttemptFails`, `tcpOutRsts` (Concepts, Part 2)
- [RFC 1213](https://www.rfc-editor.org/rfc/rfc1213.html): MIB-II, `ipInDelivers` and `icmpOutDestUnreachs` (Part 2)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP destination unreachable, code 3 port unreachable, and what the message carries (Parts 2–3)
- [RFC 9293 §3.10.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.10.7.1): a segment for a connection in the CLOSED state gets a reset (Concepts, Part 3)
- [RFC 9293 §3.3.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.3.2): TCP connection states, including why TIME-WAIT exists (Part 1)
- [udp(7)](https://man7.org/linux/man-pages/man7/udp.7.html): `ECONNREFUSED` on a connected UDP socket (Part 2)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-n`, `-l`, `-i`, `-c`, `-v` (Concepts, Parts 2–3)
- [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): `udp`, `icmp`, `tcp port`, `src host`, `dst port` (Parts 2–3)
- [journalctl(1)](https://www.man7.org/linux/man-pages/man1/journalctl.1.html): `-u`, `-n`, `--no-pager`, `-o cat` (Part 3)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): the `counter` statement, `-c` (check), `-f` (load a file), and the reject statement (Part 3)
- [RFC 768](https://www.rfc-editor.org/rfc/rfc768.html): UDP's purpose and what it leaves out (Concepts and its Going deeper)
- [netstat(8)](https://man7.org/linux/man-pages/man8/netstat.8.html): the tool ss replaces, the files it reads, and what the two queue columns count (Introduction, Concepts, Part 1)
- [sock_diag(7)](https://man7.org/linux/man-pages/man7/sock_diag.7.html): the kernel's interface for asking about sockets (Introduction)
- [RFC 1213 §5](https://www.rfc-editor.org/rfc/rfc1213.html#section-5): how the authors chose what to count, and the limit on counters (Concepts and its Going deeper)
- Steven McCanne and Van Jacobson, ["The BSD Packet Filter: A New Architecture for User-level Packet Capture"](https://www.tcpdump.org/papers/bpf-usenix93.pdf), USENIX Winter Conference, 1993: why packets are filtered in the kernel, before copying (Concepts and its Going deeper)
- [Linux kernel: Linux Socket Filtering](https://www.kernel.org/doc/html/latest/networking/filter.html): Linux's version of that filter (Concepts)
- [RFC 1122 §3.2.2](https://www.rfc-editor.org/rfc/rfc1122.html#page-38): when a host should send port unreachable, and how much of the datagram it returns; §3.2.2.1 (page 40) for port unreachable (Concepts, Part 2)
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): why the handshake has three steps (Part 1)
- [Linux kernel: Interface statistics](https://docs.kernel.org/networking/statistics.html): what the error and drop columns mean (Part 2)
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html#section-4) and [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426.html#section-5.4): syslog has no acknowledgment; messages over UDP can be lost unnoticed (Part 2)
- [Linux kernel: IP Sysctl](https://docs.kernel.org/networking/ip-sysctl.html): limits on ICMP messages, spacing of repeated SYNs (Part 2, Implementation notes)
- [RFC 6298](https://www.rfc-editor.org/rfc/rfc6298.html#section-5): the one-second first timeout and the doubling after it (Part 3)
- Jonathan Corbet, ["The return of nftables"](https://lwn.net/Articles/564095/), LWN.net, August 2013: replacing rules in one transaction (Part 3)
