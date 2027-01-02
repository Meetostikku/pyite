# Talking to ports with socat and nc

## Introduction

**What socat and nc are.** `ping` tells you a host answers, but not whether a program on a port
does. `socat` and `nc` open a connection to a port, or wait for one, and pass bytes in both
directions, so you can test a service by hand. The module's first lesson, `basics-primer`, explained
ports; this lab lets you talk to one directly.

**Where they came from.** The two tools have different histories. Netcat was announced on the Bugtraq security mailing list on October 28, 1995, by its author, known as Hobbit, as "a simple Unix utility which reads and writes data across network connections" ([Hobbit, 1995](https://seclists.org/bugtraq/1995/Oct/28)). Several other programs now go by the name nc, which is why their options differ.

socat is a separate program by Gerhard Rieger and contributors ([socat(1)](https://man7.org/linux/man-pages/man1/socat.1.html)). Its manual describes it as a utility that "establishes two bidirectional byte streams and transfers data between them".

**Where this lab fits.** This is the third lab of the series "Linux network tools for labs", after
`basics-linux-network-commands` and `basics-linux-tcpdump`. `basics-linux-scripting` comes last.

## Before you start

- `basics-linux-tcpdump`: capture filters and reading Transmission Control Protocol (TCP) flags.
- `basics-linux-network-commands`: `ss -lntp` and what `LISTEN` means.

## Scenario

`ping` tells you a host answers; it says nothing about whether a service on a port does. In this lab you talk to ports directly with `socat` and its simpler cousin `nc`: you ask `h2`'s listeners for a reply, build a small echo server on `h2`, turn `h1` into a relay that passes web connections on to `h2`, and run a server on a **Unix socket**, the kind FRR's own tools talk over.

Each time you watch the sockets with `ss` and the packets with `tcpdump`.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine | `eth1` `192.168.1.10/24`, gateway `192.168.1.1`; `eth2` `192.168.3.10/24` |
| `r1` | FRRouting (FRR) router | joins the networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24`, `eth3` `192.168.3.1/24` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### A conversation needs two ends

A Transmission Control Protocol (TCP) conversation always has a **listener** (the server, waiting on a known port) and a **client** that connects to it. `ss` (from the lab on network commands) shows the listener as `LISTEN` and each live conversation as `ESTAB`. User Datagram Protocol (UDP) has no connection: a client sends a datagram to an address and port, and whatever listens there may answer.

### socat: connect any two things

`socat` (short for socket cat) takes exactly two **addresses** and copies bytes between them in both directions until one side closes. An address can be your terminal, a TCP or UDP port, a program, or a file.

```text
socat  ADDRESS-1  ADDRESS-2
```

| socat address | Means | Example |
|---|---|---|
| `-` | your terminal: what you type in, what it prints out | `socat - TCP:192.168.2.10:22` |
| `TCP:HOST:PORT` | connect as a client | `TCP:192.168.2.10:80` |
| `TCP-LISTEN:PORT` | wait for a client on this port | `TCP-LISTEN:7000` |
| `UDP:HOST:PORT` | send datagrams | `UDP:192.168.2.10:53` |
| `UNIX-LISTEN:PATH`, `UNIX-CONNECT:PATH` | a Unix socket at this file path | `UNIX-CONNECT:/run/echo.sock` |
| `EXEC:PROGRAM` | run a program, wired to the conversation | `EXEC:cat` |

Options follow an address after commas. Two you always want on a listener: **`fork`** starts a new copy for each client, so the server keeps listening after the first one leaves, and **`reuseaddr`** lets you restart it straight away. `socat -t2` waits two seconds after your side finishes before closing, long enough for the reply.

```mermaid
flowchart LR
  A["address 1<br/>e.g. TCP-LISTEN:8080"] <-- "bytes, both ways" --> S((socat))
  S <-- "bytes, both ways" --> B["address 2<br/>e.g. TCP:192.168.2.10:80"]
```

### nc: the quick version

`nc` (netcat) is older and smaller: `nc HOST PORT` connects, `nc -l -p PORT` listens, `-u` switches to UDP, `-w 2` gives up after two seconds of silence. There are several incompatible versions of `nc` (the one here is BusyBox's), so their options differ from machine to machine. `socat` does more, the same way everywhere, which is why PYITE's hosts use it for their listeners.

### Unix sockets

A **Unix socket** is a socket with a file path instead of an address and port. Only programs on the same machine can reach it, and file permissions (`shell-first-steps-users-processes`) decide who may connect: on Linux, connecting needs write permission on the socket file (unix(7)). FRR's daemons use them for their control channel. When you type a command in `vtysh` on an FRR router, `vtysh` sends it over a Unix socket in `/var/run/frr/` to the daemon that owns it.

## Part 1 — Asking a port for an answer

### The idea

When a web page will not load, you want to know which piece is broken: the route, the server's port, or the program behind it. Connecting to the port by hand separates them: if `socat` gets an answer, the network and the listener are fine.

**Predict.** Before you try: what will `socat` print if nothing listens on the port you name?

```mermaid
flowchart LR
  S["socat or nc<br/>on h1"] -- "TCP or UDP<br/>to h2:port" --> L["listener on h2"]
  L -- "one line back" --> S
```

```show
title: "An open port and a closed port"
text: "Simulated: socat on h1 connects to TCP 22 on h2, then to TCP 7000, where nothing listens. Live mode animates your real TCP traffic on r1–h2."
live: {link: "h2:eth1", filter: "tcp", label: "TCP", color: "#1c7ed6"}
simulate:
  - caption: socat - TCP:192.168.2.10:22 sends a SYN. A socket listens on 22, so h2's kernel answers SYN-ACK.
    send:
      - {path: [h1, r1, h2], label: "SYN :22", color: "#1c7ed6"}
      - {path: [h2, r1, h1], label: "SYN-ACK", color: "#1c7ed6", at: 0.9}
  - caption: Your line goes over the connection, and the listener's one-line answer comes back to your terminal.
    send:
      - {path: [h1, r1, h2], label: "hi", color: "#e8590c"}
      - {path: [h2, r1, h1], label: "h2 tcp/22", color: "#c2255c", at: 0.9}
  - caption: Port 7000 has no listener. h2's kernel answers the SYN with a reset, RST, at once.
    send:
      - {path: [h1, r1, h2], label: "SYN :7000", color: "#1c7ed6"}
      - {path: [h2, r1, h1], label: "RST", color: "#c92a2a", at: 0.9}
  - caption: socat reports Connection refused. The network worked; only the service is missing.
    ports: {h1:eth1: {text: "refused", tone: bad}}
```

### See it

`h2` runs small listeners on TCP port 22 and UDP port 53 that answer every client with one line. Ask both, with each tool:

```bash on:h1
echo hi | socat - TCP:192.168.2.10:22
echo hi | socat - UDP:192.168.2.10:53
echo | nc -w2 192.168.2.10 22
echo hi | nc -u -w1 192.168.2.10 53
```

```text
h2 tcp/22
h2 udp/53
h2 tcp/22
h2 udp/53
```

You can speak a protocol by hand, too. A Hypertext Transfer Protocol (HTTP) web request is a few lines of text; `printf` writes them, with the `\r\n` line endings HTTP requires:

```bash on:h1
printf 'GET / HTTP/1.0\r\n\r\n' | socat - TCP:192.168.2.10:80
```

```text
HTTP/1.0 200 OK
Server: SimpleHTTP/0.6 Python/3.12.13
Date: Mon, 07 Dec 2026 03:43:29 GMT
Content-type: text/html
Content-Length: 14
Last-Modified: Mon, 07 Dec 2026 03:40:05 GMT

hello from h2
```

That is what `curl` and your browser send and receive, without the decoration. Now a port where nothing listens:

```bash on:h1
echo hi | socat - TCP:192.168.2.10:7000
```

```text
2026/12/07 03:43:30 socat[591] E connect(5, AF=2 192.168.2.10:7000, 16): Connection refused
```

### What happened

Each command opened a socket and sent your line. For TCP, the kernel on `h2` completed a handshake only because something listened on the port; on 7000 it answered the synchronize (SYN) packet with a reset, which `socat` reports as `Connection refused`. That is a useful result: `h2` is reachable and its kernel answered, so the problem is the missing service, not the network. A silent timeout instead would point at the path or a firewall.

<details class="deeper"><summary>Going deeper: the four answers a TCP port test can give</summary>

A connection attempt ends in one of four ways, and each one tells you something different about
where the problem is:

| What the client sees | What came back on the wire | What it proves |
|---|---|---|
| connected, data flows | `SYN-ACK`, then the reply | path, host and service all work |
| `Connection refused`, at once | a TCP reset (RST) from the destination | path and host work; nothing listens on that port |
| `No route to host` or `Network is unreachable`, at once | an Internet Control Message Protocol (ICMP) Destination Unreachable, often from a router or firewall on the way | something on the path rejected it, and said so |
| hangs, then `Connection timed out` | nothing at all | a firewall silently dropped it, the host is down, or the reply took a broken return path |

Firewalls are configured either to **drop** (silence, the last row) or to **reject** (an RST or an
ICMP message, the middle rows). A rejected test fails fast and clearly; a dropped one hangs until
it times out. When you see a
refusal, check *who* sent it with `tcpdump`: an RST whose source is the server proves the server's
kernel answered, while an ICMP message from a router's address points at that router.

</details>

```quiz
question: "socat to TCP port 7000 on h2 prints Connection refused at once. What does that tell you?"
choices:
  - text: "h2 is reachable and its kernel answered the SYN with a reset: the service is missing, not the network"
    correct: true
    why: "A refusal needs a working path both ways. A firewall or a broken route would give a silent timeout."
  - text: "The route to h2 is broken"
    why: "Then nothing would come back, and socat would time out instead."
  - text: "socat doesn't support port 7000"
    why: "Any port works; nothing was listening there."
```

```quiz
question: "Why does the HTTP request written with printf need \\r\\n line endings?"
choices:
  - text: "HTTP requires carriage return plus line feed at the end of each header line"
    correct: true
    why: "curl and browsers send exactly that; socat lets you speak the protocol by hand."
  - text: "socat strips plain newlines"
    why: "socat passes bytes through unchanged; the protocol is what demands \\r\\n."
  - text: "So the shell doesn't run the line"
    why: "printf only formats text; the line endings are for the web server."
```

## Part 2 — Your own listener, and watching it

### The idea

To test a path or a firewall rule you often need a service that isn't there yet. `socat` makes one in a line. The simplest useful server is an **echo** server: it sends back whatever it receives, so you can see that bytes made the round trip.

**Predict.** With `EXEC:cat`, each client gets its own `cat` program, which copies its input to its output. What will a client that sends `hello-echo` receive?

```show
title: "The echo server on h2, port 7000"
text: "Live mode animates your real port 7000 traffic on r1–h2 once Task 1 is done. Simulate shows the sockets and processes on h2."
live: {link: "h2:eth1", filter: "tcp port 7000", label: "TCP :7000", color: "#1c7ed6"}
tables:
  "h2: socat":
    columns: [process, socket]
    rows:
      - ["socat (listener)", "LISTEN *:7000"]
simulate:
  - caption: The listener waits on port 7000.
  - caption: A client on h1 connects. fork makes socat start a child for it, wired to a fresh cat.
    send:
      - {path: [h1, r1, h2], label: "SYN :7000", color: "#1c7ed6"}
    tables: {"h2: socat": {set: [["socat child + cat", "ESTAB 7000 ↔ h1"]]}}
  - caption: The client's 11 bytes reach cat, and cat writes the same 11 bytes back.
    send:
      - {path: [h1, r1, h2], label: "hello-echo", color: "#e8590c"}
      - {path: [h2, r1, h1], label: "hello-echo", color: "#c2255c", at: 0.9}
  - caption: The client closes; the child and its cat exit. The listener is still there for the next client.
    tables: {"h2: socat": {del: ["socat child + cat"]}}
```

**Task 1.** On `h2`, start a TCP echo server on port 7000 in the background, and check it is listening:

```bash on:h2
socat TCP-LISTEN:7000,fork,reuseaddr EXEC:cat &
ss -lntp | grep 7000
```

```text
LISTEN 0      5                  *:7000             *:*    users:(("socat",pid=121,fd=5)) 
```

The `&` gives you the prompt back while it runs (`shell-first-steps-users-processes`); it keeps running as long as the terminal stays open. Now use it from `h1`, holding one connection open for three seconds so you can catch it with `ss`:

```bash on:h1
echo hello-echo | socat - TCP:192.168.2.10:7000
(sleep 3; echo slow) | socat - TCP:192.168.2.10:7000 &
ss -ntp
```

```text
hello-echo
State Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess                        
ESTAB 0      0       192.168.1.10:34182 192.168.2.10:7000 users:(("socat",pid=609,fd=5))
slow
```

The `ESTAB` line is the conversation seen from `h1`: local address and temporary port, peer address and port 7000, and the `socat` client that owns it. To see the packets, capture on `h2` while you send one more line from `h1`:

```bash on:h2
tcpdump -i eth1 -n -c 10 'tcp port 7000'
```

```bash on:h1
echo hello-echo | socat - TCP:192.168.2.10:7000
```

You will see the handshake (`[S]`, `[S.]`, `[.]`), your 11 bytes (`length 11`) going one way, the same 11 coming back, and the close (`[F.]`).

### What happened

`TCP-LISTEN` opened a listening socket, and `fork` made `socat` start a child for each client, wired to a fresh `cat`. `ps` on `h2` would show the listener and, during a conversation, one child per client. `socat -v` prints every chunk of data it relays, which makes a quick protocol debugger.

<details class="deeper"><summary>Going deeper: the system calls behind a listener, and how a conversation ends</summary>

Every TCP server, from this one-line `socat` to a large web server, makes the same few requests to
the kernel:

1. `socket()` creates an endpoint; `bind()` attaches it to a port (7000), on every address unless
   told otherwise.
2. `listen(backlog)` makes it a listener. From then on the **kernel** completes handshakes by itself
   and queues finished connections, up to `backlog` of them. `socat` asks for 5, which is the `5`
   you saw in the `Send-Q` column of `ss -lntp`.
3. `accept()` takes one finished connection off the queue and returns a new socket for it. With
   `fork`, `socat` then starts a child process to handle that socket and goes back to `accept()`.

The close has a sequence of its own. The side that finishes first sends `FIN`; the other
acknowledges it and, when it's done too, sends its own `FIN`. Until then the connection is
**half-closed**: one direction is finished, the other can still carry data.

That's exactly what
your echo test relies on. `echo` finishes, so the client's `socat` closes its sending side, but it
keeps reading for up to `-t` seconds (0.5 by default) so the echoed bytes can still come back.

The
side that sent the first `FIN` then holds the connection in `TIME-WAIT` for 60 seconds on Linux,
which is why `ss -nt` right after a test shows it. The reuseaddr option lets a new socket bind to a port
that is still partly in use.

</details>

```quiz
question: "With TCP-LISTEN:7000,fork EXEC:cat, two clients connect at once. What runs on h2?"
choices:
  - text: "The listener, plus one child socat and one cat per client"
    correct: true
    why: "fork starts a child for each connection, so clients don't share a cat."
  - text: "One cat shared by both clients"
    why: "Without fork, socat would serve one client and exit; with it, each gets its own."
  - text: "Nothing new: the second client is refused"
    why: "fork is exactly what lets more than one client connect."
```

```quiz
question: "ss on h1 shows ESTAB 192.168.1.10:41234 192.168.2.10:7000. What is 41234?"
choices:
  - text: "h1's temporary source port for this connection"
    correct: true
    why: "Clients pick a free high port; the server side is the well-known port 7000."
  - text: "The echo server's port on h2"
    why: "That's 7000, on the peer side."
  - text: "socat's process ID"
    why: "ss shows the owning process separately, in users:(...)."
```

## Part 3 — Relaying a port, and Unix sockets

### The idea

A **relay**, or port forwarder, listens on one port and connects each client onward to another host and port. It is how you reach a service through a jump host, move a service to a new port without touching clients, or put a capture point in the middle of a conversation.

```mermaid
sequenceDiagram
  participant C as curl (h1)
  participant R as socat relay (h1:8080)
  participant W as web server (h2:80)
  C->>R: connect 127.0.0.1:8080
  R->>W: new connection 192.168.1.10 → port 80
  C->>R: GET /
  R->>W: GET /
  W->>R: 200 OK, hello from h2
  R->>C: 200 OK, hello from h2
```

**Predict.** When `curl` on `h1` fetches `http://127.0.0.1:8080/` through the relay, which Internet Protocol (IP) source address will `h2`'s web server see: `127.0.0.1` or `192.168.1.10`?

```show
title: "The relay makes a second connection"
text: "Simulated: curl on h1 fetches http://127.0.0.1:8080/ through socat. Live mode animates the real port 80 traffic on r1–h2."
live: {link: "h2:eth1", filter: "tcp port 80", label: "TCP :80", color: "#1c7ed6"}
tables:
  "h1: ss -nt":
    columns: [connection, local, peer]
    rows: []
simulate:
  - caption: curl connects to 127.0.0.1:8080. This connection never leaves h1, so no packet crosses a link.
    tables: {"h1: ss -nt": {set: [["1: curl ↔ relay", "127.0.0.1:x", "127.0.0.1:8080"]]}}
  - caption: socat accepts it and opens a new connection of its own to h2 port 80, with h1's address 192.168.1.10 as the source.
    send:
      - {path: [h1, r1, h2], label: "SYN :80", color: "#1c7ed6"}
    tables: {"h1: ss -nt": {set: [["2: relay ↔ h2", "192.168.1.10:y", "192.168.2.10:80"]]}}
  - caption: socat copies curl's GET into connection 2, and h2 answers. h2 only ever sees 192.168.1.10.
    send:
      - {path: [h1, r1, h2], label: "GET /", color: "#e8590c"}
      - {path: [h2, r1, h1], label: "200 OK", color: "#c2255c", at: 0.9}
  - caption: socat copies the answer back into connection 1, and curl prints hello from h2.
    ports: {h1:eth1: {text: "hello from h2", tone: ok}}
```

```show
title: Two connections, as a ladder
text: curl talks to socat on h1; socat talks to the web server on h2. They are two separate TCP connections.
simplifies: Addresses and ports from h2's capture in the lab's own run. Connection 1 never leaves h1, so no capture shows its port; the closing packets are left out.
scene:
  type: ladder
  parties: [{curl: "curl (h1)"}, {relay: "socat :8080 (h1)"}, {web: "web :80 (h2)"}]
  from: "basics-linux-socat: tcpdump on h2 eth1, socat relay on h1"
simulate:
  - caption: curl connects to 127.0.0.1:8080. socat's listening socket accepts it inside h1.
    send: [{from: curl, to: relay, label: "connect to 127.0.0.1:8080"}]
    mark: {relay: {text: "connection 1", tone: info}}
  - caption: socat opens a connection of its own to h2, with the usual three-packet handshake, from h1's address 192.168.1.10 and a new port, 48040.
    send:
      - {from: relay, to: web, label: "let's connect, from :48040 (SYN)", pdu: {proto: TCP SYN, Source IP: 192.168.1.10, Source port: "48040", Destination IP: 192.168.2.10, Destination port: "80"}, new: [Source port]}
      - {from: web, to: relay, label: "yes, let's (SYN-ACK)", at: 0.8}
      - {from: relay, to: web, label: "connected (ACK)", at: 1.6}
    mark: {web: {text: "connection 2", tone: info}}
  - caption: socat copies curl's GET into connection 2. h2 only ever sees 192.168.1.10, never 127.0.0.1.
    send:
      - {from: curl, to: relay, label: "page please (GET /)"}
      - {from: relay, to: web, label: "page please (GET /)", at: 0.8}
  - caption: The answer comes back the same way, and curl prints it.
    send:
      - {from: web, to: relay, label: "hello from h2"}
      - {from: relay, to: curl, label: "hello from h2", at: 0.8}
    mark: {curl: {text: "hello from h2", tone: ok}}
```

**Task 2.** On `h1`, relay TCP port 8080 to `h2`'s web server, then fetch a page through it:

```bash on:h1
socat TCP-LISTEN:8080,fork,reuseaddr TCP:192.168.2.10:80 &
ss -lntp | grep 8080
curl http://127.0.0.1:8080/
```

```text
LISTEN 0      5                  *:8080             *:*    users:(("socat",pid=619,fd=5)) 
hello from h2
```

Capture on `h2` while you fetch it again to see which source address arrives:

```bash on:h2
tcpdump -i eth1 -n -c 3 'tcp port 80'
```

```bash on:h1
curl http://127.0.0.1:8080/
```

```text
03:43:41.827876 IP 192.168.1.10.48040 > 192.168.2.10.80: Flags [S], seq 3904204178, win 64240, options [mss 1460,sackOK,TS val 2138411860 ecr 0,nop,wscale 7], length 0
03:43:41.827889 IP 192.168.2.10.80 > 192.168.1.10.48040: Flags [S.], seq 851329131, ack 3904204179, win 65160, options [mss 1460,sackOK,TS val 4128070887 ecr 2138411860,nop,wscale 7], length 0
03:43:41.827906 IP 192.168.1.10.48040 > 192.168.2.10.80: Flags [.], ack 1, win 502, options [nop,nop,TS val 2138411860 ecr 4128070887], length 0
```

### Unix sockets

```mermaid
flowchart LR
  V["vtysh"] -- "/var/run/frr/zebra.vty" --> Z["zebra"]
  O["ospfd, bgpd"] -- "/var/run/frr/zserv.api" --> Z
```

On `r1`, list the Unix sockets FRR listens on. The `s` at the start of the permissions marks a socket file:

```bash on:r1
ls -l /var/run/frr/
ss -xlp | grep frr
```

```text
u_str LISTEN 0      5       /var/run/frr/watchfrr.vty 35372826            * 0    users:(("watchfrr",pid=19,fd=8))                   
u_str LISTEN 0      5          /var/run/frr/zserv.api 35377458            * 0    users:(("zebra",pid=28,fd=9))                      
u_str LISTEN 0      5          /var/run/frr/zebra.vty 35377476            * 0    users:(("zebra",pid=28,fd=29))                     
u_str LISTEN 0      5     /var/run/frr/mgmtd_fe.sock 35372846            * 0    users:(("mgmtd",pid=33,fd=9))                      
u_str LISTEN 0      5     /var/run/frr/mgmtd_be.sock 35372847            * 0    users:(("mgmtd",pid=33,fd=10))                     
```

`-x` means Unix sockets. Each `.vty` socket is a daemon's command channel that `vtysh` connects to; `zserv.api` is zebra's control socket (the zebra docs call it the zapi socket), where routing daemons such as `ospfd` hand their routes to `zebra`.

```show
title: "A Unix socket: no packets on any link"
text: "echo hello-unix | socat - UNIX-CONNECT:/run/echo.sock on h1, after Task 3. Both ends are on h1; the kernel passes the bytes between them."
simplifies: From the lab's own run, as the README prints it. The kernel is drawn as the socket file it serves; closing the connection is left out.
scene:
  type: ladder
  parties: [{client: "socat client (h1)"}, {sock: "kernel: echo.sock"}, {server: "socat + cat (h1)"}]
  from: "basics-linux-socat: Task 3 on h1, socat and ls -l on pyite/host"
start:
  mark: {sock: {text: "srwxr-xr-x, 0 bytes", tone: muted}}
simulate:
  - caption: "The server (UNIX-LISTEN) made the socket file /run/echo.sock. ls -l shows it with an s, for socket, and a size of 0: no data is ever stored in it. It is only a name to connect to."
    mark: {server: {text: listening, tone: info}}
  - caption: The client connects by the file's path, not by an address and port. The kernel checks the file's permissions, then joins the two ends.
    send:
      - {from: client, to: sock, label: "connect to /run/echo.sock"}
      - {from: sock, to: server, label: "a new connection", at: 0.8}
  - caption: hello-unix goes to the server, which hands it to cat. Nothing crosses eth1, so tcpdump on any interface would see nothing.
    send:
      - {from: client, to: sock, label: hello-unix}
      - {from: sock, to: server, label: hello-unix, at: 0.8}
    mark: {sock: {text: "no packets on eth1", tone: info}}
  - caption: cat writes the line straight back, and the client prints it.
    send:
      - {from: server, to: sock, label: "hello-unix (cat's copy)"}
      - {from: sock, to: client, label: hello-unix, at: 0.8}
    mark: {client: {text: hello-unix, tone: ok}}
```

**Task 3.** On `h1`, run an echo server on the Unix socket `/run/echo.sock`, then connect to it:

```bash on:h1
socat UNIX-LISTEN:/run/echo.sock,fork,unlink-early EXEC:cat &
sleep 1
ls -l /run/echo.sock
echo hello-unix | socat - UNIX-CONNECT:/run/echo.sock
```

```text
srwxr-xr-x    1 root     root             0 Dec  7 03:43 /run/echo.sock
hello-unix
```

`unlink-early` removes an old socket file left at that path, so you can restart the server. The `sleep 1` gives the background `socat` a moment to create the socket file: pasted as one block, the next line would otherwise run first and find nothing there.

### What happened

`h2` saw source address `192.168.1.10`, not `127.0.0.1`: the relay made a **new** connection of its own, out of `eth1`, and copied bytes between the two. That is the trade-off of every relay and proxy: it works with any TCP service, but the server sees the relay, not the original client.

The Unix socket carried the same bytes with no IP, no port and no packets on any wire, which is why `tcpdump` on an interface can't see `vtysh` talking to `zebra`.

<details class="deeper"><summary>Going deeper: a relay is not Network Address Translation (NAT)</summary>

Two very different mechanisms can both "forward port 8080 to `h2:80`", and they behave differently
in a capture and in failures:

| | Relay or proxy (this lab) | Destination NAT |
|---|---|---|
| TCP connections | two: client to relay, relay to server | one, end to end |
| Who does it | a program in user space (`socat`, a load balancer) | the kernel, rewriting addresses in each packet |
| Source address the server sees | the relay's | the original client's |
| Handshake | the relay answers the client's `SYN` itself, before the server is even contacted | the server's own `SYN-ACK` reaches the client |
| Each side's Maximum Segment Size (MSS) and window | negotiated separately on each leg | negotiated end to end |
| If the server is down | the client connects, then the relay closes it | the client gets the server-side failure directly |

Because a proxy hides the client, protocols added ways to carry it along: web proxies add an
`X-Forwarded-For` HTTP header, and load balancers can prefix each connection with a short "proxy
protocol" line giving the original addresses. NAT needs neither, but only works when the server's
replies come back through the same NAT device. The IP services module builds NAT.

</details>

> **Think about it:** Your relay listens on `*:8080`, every address of `h1`. Who besides you could now reach `h2`'s web server through it? How would you limit it to `h1` itself?

```quiz
question: "curl on h1 fetches http://127.0.0.1:8080/ through your relay. Which source address does h2's web server see?"
choices:
  - text: "192.168.1.10: the relay makes a new connection of its own out of eth1"
    correct: true
    why: "Every relay and proxy hides the real client unless it passes it on in the protocol."
  - text: "127.0.0.1, curl's address"
    why: "127.0.0.1 never leaves h1; the relay's onward connection uses h1's eth1 address."
  - text: "192.168.2.1, r1's address"
    why: "r1 routes the packet without changing its source address."
```

```quiz
question: "What is /var/run/frr/zserv.api on r1?"
choices:
  - text: "A Unix socket where routing daemons such as ospfd hand their routes to zebra"
    correct: true
    why: "Unix sockets connect programs on the same machine, through a file path instead of an address and port."
  - text: "A TCP port FRR listens on"
    why: "It's a socket file (s in the permissions), not a network port."
  - text: "A log file"
    why: "Logs are ordinary files; this is a socket you connect to."
```

## Summary

- A TCP conversation needs a listener on a known port and a client that connects to it. UDP has no connection: a client just sends a datagram.
- socat takes two addresses and copies bytes between them in both directions. nc is a smaller tool for the same quick tests.
- Connecting to a port by hand separates a network fault from a missing service. A refusal means the host answered but nothing listens; silence points at the path or a firewall.
- You built an echo server with socat. The fork option gave each client its own copy, so the server kept listening.
- A relay accepts a connection and opens a second one of its own, so the web server saw the relay's address and not the original client's.
- A Unix socket has a file path in place of an address and port, and only programs on the same machine can reach it. FRR's vtysh talks to the daemons that way.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Listener | The server end of a conversation, waiting on a known port | A conversation needs two ends |
| Client | The end that connects to a listener | A conversation needs two ends |
| socat address | One of the two things socat connects: a terminal, a port, a program or a file | socat: connect any two things |
| fork | A socat option that starts a new copy for each client | socat: connect any two things |
| Echo server | A server that sends back whatever it receives | Part 2 — Your own listener, and watching it |
| Relay (port forwarder) | Listens on one port and connects each client onward to another host and port | Part 3 — Relaying a port, and Unix sockets |
| Unix socket | A socket with a file path in place of an address and port | Unix sockets |
| Half-closed | One direction of a TCP connection is finished while the other can still carry data | Part 2 — Your own listener, and watching it |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-linux-socat
```

## Security lens

- A relay quietly opens a path around firewalls: anything that can reach `h1:8080` now reaches `h2:80`, and `h2`'s logs blame `h1`.
- Attackers use the same tools, `socat` and `nc`, for reverse shells (`EXEC:/bin/sh` on a listener) and to move through a network one hop at a time.
- Notice it: `ss -lntp` shows unexpected listeners and the program behind each; `ps` shows `socat` or `nc` command lines with `EXEC`.
- Stop it: bind test listeners to `127.0.0.1` (`TCP-LISTEN:8080,bind=127.0.0.1`), stop them when done, and filter which sources may reach a port.

## Further consideration

1. Why does a TCP client to a closed port fail at once with "connection refused", while the same test with UDP often just waits?
2. FRR's daemons talk over Unix sockets, not TCP on `127.0.0.1`. What does that gain them?

## Reference

- [socat manual](https://man7.org/linux/man-pages/man1/socat.1.html): address types and the `fork`, `reuseaddr`, `bind` and unlink-early options (Parts 1 to 3)
- [BusyBox nc](https://busybox.net/downloads/BusyBox.html): the `nc` options on the lab hosts (Part 1)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-x` and `-p` (Parts 2 and 3)
- [FRR: vtysh](https://docs.frrouting.org/en/latest/vtysh.html): `vtysh` connects to the daemons through Unix sockets in /var/run/frr (Part 3). [FRR: zebra](https://docs.frrouting.org/en/latest/zebra.html): the zebra control socket (zapi) (Part 3)
- [unix(7)](https://man7.org/linux/man-pages/man7/unix.7.html): connecting to a Unix socket on Linux requires write permission on the socket file (Concepts)
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): connection setup and the reset for a closed port (Part 1); §3.6: closing a connection, half-close and TIME-WAIT (Part 2 fold)
- [listen(2)](https://man7.org/linux/man-pages/man2/listen.2.html) and [accept(2)](https://man7.org/linux/man-pages/man2/accept.2.html): the backlog and the accept queue (Part 2 fold)
- [HAProxy proxy protocol specification](https://www.haproxy.org/download/2.8/doc/proxy-protocol.txt): passing the original client address through a proxy (Part 3 fold)
- [socat manual, backlog and -t](https://man7.org/linux/man-pages/man1/socat.1.html): the listen backlog defaults to 5; after one side reaches end of file socat waits 0.5 seconds by default (Part 2 fold)
- [include/net/tcp.h, `TCP_TIMEWAIT_LEN`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/include/net/tcp.h): Linux holds TIME-WAIT for 60 seconds (Part 2 fold)
- Hobbit, ["New tool available: Netcat"](https://seclists.org/bugtraq/1995/Oct/28), Bugtraq mailing list, October 28, 1995: the announcement and the author's description (Introduction)
- [socat(1)](https://man7.org/linux/man-pages/man1/socat.1.html): DESCRIPTION and AUTHOR (Gerhard Rieger and contributors); the `backlog` default of 5, `-t` default of 0.5 seconds, `reuseaddr`, `unlink-early` (Introduction, Concepts, Part 2 fold)
