# Sockets and the four numbers

## Scenario

An office PC (`client`) uses a web and chat server (`server`) in a data centre. Between them is a
slow Wide Area Network (WAN) link, `r1`–`r2`: 10 Mbit/s and 20 ms each way. The web server already
runs. The chat service hasn't been started yet. You'll start it, connect to it, and see how the
Transmission Control Protocol (TCP) keeps track of one conversation.

| Node | Role | Address |
|---|---|---|
| `client` | office PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | office router (FRR) | eth1 `192.168.1.1/24`, eth2 `10.0.1.0/31` → r2 |
| `r2` | data centre router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.2.1/24` |
| `server` | web (port 80) and chat (port 7000) server | `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### Why TCP needs sockets and ports

The Internet Protocol (IP) delivers a packet to a host's network interface, and stops there. One
host runs dozens of programs at the same time — a web server, a chat service, a Secure Shell (SSH)
daemon, and multiple client tabs. TCP's first job is **demultiplexing**: handing each arriving
segment to the exact program and the exact conversation it belongs to.

To do that, TCP uses 16-bit **port numbers** (0–65535) in the first four bytes of every TCP header:
a **source port** and a **destination port** (Request for Comments (RFC) 9293 §3.1). Well-known
ports (0–1023) identify standard services such as Hypertext Transfer Protocol (HTTP) on 80 or SSH
on 22. Registered ports (1024–49151) identify user services such as our chat daemon on 7000. When a
client opens a new outgoing connection, the operating system picks an unused **ephemeral port**
(32768–60999 by default on Linux, controlled by `net.ipv4.ip_local_port_range`).

### The 4-tuple and the Transmission Control Block

A single TCP connection is uniquely identified across the entire network by four values, called the
**4-tuple** (RFC 9293 §3.3.1):

- **Source IP address** and **Source port**
- **Destination IP address** and **Destination port**

Because all four numbers together form the lookup key, one server listening on `192.168.2.10:7000`
can serve thousands of simultaneous connections — even hundreds from the *same* client IP — as long
as each connection uses a different client ephemeral port.

Inside the kernel, each active connection has its own **socket** backed by a **Transmission Control
Block (TCB)**: a data structure storing the 4-tuple, current connection state (`LISTEN`, `ESTAB`,
`TIME-WAIT`, and so on), sequence and acknowledgement numbers, send and receive buffers, and timers.

```mermaid
flowchart TD
  P["Arriving IP + TCP segment<br/>(src IP:port, dst 192.168.2.10:7000)"] --> H["Kernel hashes 4-tuple"]
  H --> E{"Matches an ESTAB<br/>socket TCB?"}
  E -- yes --> D["Deliver to connected<br/>socket's Recv-Q"]
  E -- no --> L{"Matches a LISTEN<br/>socket on port 7000?"}
  L -- yes --> Q["Hand to listening socket<br/>(new handshake)"]
  L -- no --> R["Reply with TCP RST"]
```

### Listening sockets versus connected sockets

A server does not handle clients on the socket it listens on. Instead, TCP uses a two-stage model:

1. **Listening socket (`LISTEN`):** the application calls `bind()` and `listen()` on a local IP
   (often `0.0.0.0`, meaning any local IPv4 address) and port (here `7000`), with a **backlog**
   size. The peer address and port are wildcards (`0.0.0.0:*`) because no peer is attached yet.
2. **Connected socket (`ESTAB`):** when a client completes the three-way handshake, the kernel
   creates a brand-new socket populated with all four numbers of that client's 4-tuple and places it
   in the listener's accept queue. When the application calls `accept()`, it receives that new
   socket for reading and writing, while the original listening socket stays in `LISTEN` waiting for
   the next caller.

### Reading `ss` output

Linux's `ss` (socket statistics) reads the kernel's socket table directly via netlink. Every column
matters, and two columns change meaning depending on socket state:

| Column | On a `LISTEN` socket | On an `ESTAB` socket |
|---|---|---|
| `State` | `LISTEN` (waiting for incoming connections) | `ESTAB` (active, full-duplex data transfer) |
| `Recv-Q` | Current number of completed connections waiting for `accept()` | Bytes received by TCP that the application has not read yet |
| `Send-Q` | Maximum accept-queue backlog the application requested | Bytes written by the application that are unsent or unacknowledged |
| `Local Address:Port` | Bound IP (`0.0.0.0` = all interfaces) and listening port | This host's IP and port for this connection |
| `Peer Address:Port` | `0.0.0.0:*` (any remote host and port) | The remote host's IP and port |

For the broader overview of TCP's byte stream, sequence numbers and windows, see `tcp-primer`.

## Before you start

- `basics-packets`: what a port is.

The routers only forward packets and slow the WAN down. Everything TCP does here happens on the two
Linux hosts, and you read it with `ss`, the socket statistics tool.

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
it receives (`reuseaddr` lets it rebind immediately even if old sockets linger in `TIME-WAIT`, and
`fork` spawns a handler process for each accepted connection):

```bash on:server
setsid nohup socat TCP4-LISTEN:7000,reuseaddr,fork EXEC:cat >/dev/null 2>&1 </dev/null &
ss -ltn
```

```text
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      5            0.0.0.0:80        0.0.0.0:*
LISTEN 0      5            0.0.0.0:7000      0.0.0.0:*
```

In `ss -ltn`, `-l` filters to listening sockets, `-t` selects TCP, and `-n` prints numeric ports
instead of service names. Both `80` and `7000` bind `0.0.0.0` (all IPv4 addresses on `server`) with
`Peer Address:Port` set to `0.0.0.0:*`. Notice `Recv-Q = 0` (no unaccepted connections queued) and
`Send-Q = 5` (the listen backlog limit — keep that `5` in mind; it comes back in the SYN-flood lab).

```show
title: One listener, one socket per conversation
text: Simulated. Watch the sockets table on server, not the packets.
tables:
  "server: sockets":
    columns: [socket, local, remote, state]
    rows:
      - [listener, "0.0.0.0:7000", "*:*", LISTEN]
simulate:
  - caption: server's listening socket waits on port 7000. It isn't talking to anyone yet.
  - caption: client asks for a connection to 192.168.2.10, port 7000.
    send:
      - {path: [client, r1, r2, server], label: "connect to :7000", color: "#1c7ed6"}
  - caption: server agrees, and the kernel makes a new socket just for this conversation, named by both ends' addresses and ports.
    send:
      - {path: [server, r2, r1, client], label: "agreed", color: "#1c7ed6"}
    tables: {"server: sockets": {set: [[conn 1, "192.168.2.10:7000", "192.168.1.10:(client's port)", ESTAB]]}}
  - caption: The listener is still there, ready for the next client. Data on this connection goes to the new socket.
    send:
      - {path: [client, r1, r2, server], label: "hello", color: "#e8590c"}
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
```

### What happened

Both ends show one `ESTAB` (established) line with the same four numbers, mirrored:

```text
client:  192.168.1.10:48234   192.168.2.10:7000
server:  192.168.2.10:7000    192.168.1.10:48234
```

`client` chose only its own source port, at random from its ephemeral range (32768–60999 on Linux).
Its source IP was fixed by the route to `192.168.2.10`, and the destination IP and port were fixed
by the service. Both `Recv-Q` and `Send-Q` are `0` because neither side has unread or unacknowledged
bytes. Connect a second time and only the client's ephemeral port changes, creating a second `ESTAB`
socket while `ss -ltn` on `server` still shows the original listener untouched.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tcp-connections-sockets
```

Then go on with **Next lab ▶**.

## Security lens

- Every listening socket is a door. An attacker scans for them by sending a connection request to
  each port and seeing which ones answer.
- Notice it: `ss -ltn` lists your own open doors; anything you don't recognise shouldn't be there.
- Stop it: run only the services you need, and listen on one address (`TCP4-LISTEN:7000,bind=192.168.2.10`)
  rather than `0.0.0.0` when a service is meant for one network.

## Further consideration

1. A proxy opens a new connection to the same server for every user request. Only one of the four
   numbers can change. How many connections can it hold open at once, and what could you change to
   allow more?
2. Why does each accepted connection get its own socket, rather than the server answering everyone
   from the listening one?

## Reference

- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293#section-3.1): TCP header format, source and destination ports
- [RFC 9293 §3.3.1](https://www.rfc-editor.org/rfc/rfc9293#section-3.3.1): connections identified by a pair of sockets (4-tuple) and the TCB
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): listing sockets, `Recv-Q`/`Send-Q`, and states
- [socat(1)](https://linux.die.net/man/1/socat): `TCP4-LISTEN` and `TCP` addresses
