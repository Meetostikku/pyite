# IP services basics

A router does more than forward packets. It shares one public address among a whole office,
decides which traffic may pass, lets engineers log in safely, keeps the right time and reports what
it sees. These are the **Internet Protocol (IP) services**, and every network you'll ever look after runs them. This
lesson gives you the ideas behind the module's labs, with no commands.

## Sharing addresses

There are only about four billion IP version 4 (IPv4) addresses, far fewer than the devices that
want one. So homes and offices number their machines with **private** addresses, such as
`192.168.1.0/24`. Anyone may reuse them, and the Internet never carries them. The blocks are set
out in Request for Comments (RFC) 1918. To reach the Internet, a private machine borrows the
router's one **public** address.

**Network Address Translation (NAT)** is that borrowing. As a packet leaves, the router rewrites its
private source address to a public one, and writes down what it did. When the reply comes back to
the public address, the router looks up its note and puts the private address back.

The router's **inside** interface faces the private network; its **outside** interface faces the
Internet. Translation happens as packets cross between them.

```show
title: NAT rewrites on the way out and back on the way in
text: A laptop with a private address fetches a page through the office router.
simplifies: One laptop and one conversation; the table holds addresses only (PAT, next, adds ports).
stage:
  nodes:
    laptop: {at: [40, 130], kind: host, label: 192.168.1.10}
    rtr: {at: [260, 130], label: router}
    server: {at: [480, 130], kind: host, label: 198.51.100.7}
  links:
    - {a: laptop, b: rtr, b_if: inside}
    - {a: rtr, b: server, a_if: outside}
start:
  ports: {rtr:inside: {text: inside, tone: info}, rtr:outside: {text: "outside 203.0.113.5", tone: info}}
tables:
  "router: NAT table":
    columns: [inside address, outside address]
    rows: []
simulate:
  - caption: The laptop sends a request with source 192.168.1.10. That private address can't cross the Internet.
    send: [{from: laptop, to: rtr, label: "src 192.168.1.10", color: "#e8590c"}]
  - caption: As the packet leaves by the outside interface, the router rewrites the source to its public address and writes the mapping down.
    send: [{from: rtr, to: server, label: "src 203.0.113.5", color: "#e8590c"}]
    tables: {"router: NAT table": {set: [[192.168.1.10, 203.0.113.5]]}}
  - caption: The reply's destination is 203.0.113.5. The router looks up its note and puts 192.168.1.10 back as the destination before sending it inside.
    send:
      - {from: server, to: rtr, label: "dst 203.0.113.5", color: "#c2255c"}
      - {from: rtr, to: laptop, label: "dst 192.168.1.10", color: "#c2255c", at: 0.8}
```

## Many hosts, one address: PAT

With one public address and a hundred laptops, rewriting the address alone isn't enough: two replies
to the same public address would be indistinguishable. **Port Address Translation (PAT)** rewrites
the source port as well, giving each conversation its own port on the public address. Most home
routers do exactly this, and call it NAT. The standards, in RFC 3022, call it
Network Address Port Translation (NAPT); vendors say PAT, "NAT overload" or "masquerade".

| Inside (private) | Outside (public) | Remote server |
|---|---|---|
| `192.168.1.10:51734` | `203.0.113.5:40001` | `198.51.100.7:443` |
| `192.168.1.11:51734` | `203.0.113.5:40002` | `198.51.100.7:443` |
| `192.168.1.10:51990` | `203.0.113.5:40003` | `192.0.2.80:443` |

The two laptops picked the same client port, 51734, by chance. The router gave them different
outside ports, so their replies don't mix. It's like a company switchboard: every call goes out
from the same main number, and the operator remembers which extension each call belongs to.

<details class="deeper"><summary>Going deeper: what a translation entry really holds, and how long it lives</summary>

A real translation is keyed on more than an address and a port. For the Transmission Control
Protocol (TCP) and the User Datagram Protocol (UDP) the router tracks the **5-tuple**: protocol, source address, source port, destination
address, destination port. For a ping (Internet Control Message Protocol, ICMP), which has no
ports, it uses the echo **identifier** field in the same role as a port.

**How many conversations fit?** The port field is 16 bits, so one public address offers at most
65,535 ports per protocol, and fewer in practice: Linux, for example, gives an ordinary connection a
port from 1024 to 65535 only. It keeps the low ports for connections that already came from a
low port. A NAT can reuse the same outside port for conversations to *different* remote servers,
which raises the ceiling. Even so, carrier-grade NATs serving thousands of customers still run out.
The symptom is new connections failing while old ones keep working.

**How long a row lives.** Rows are removed after a quiet period. RFC 4787 (REQ-5) says a UDP mapping
must last at least 2 minutes and recommends 5; RFC 5382 (REQ-5) says an established TCP mapping must
last at least 2 hours 4 minutes. Linux uses 120 s for an idle UDP stream and 5 days for an
established TCP connection. A row that expires while the application still thinks the conversation
is open is the classic "the session dies after the user goes to lunch" ticket.

**Mapping behaviour.** RFC 4787 also defines how a NAT reuses mappings. An **endpoint-independent**
NAT gives `192.168.1.10:51734` the same outside port whichever server it talks to; peer-to-peer
applications (voice, games) rely on this to punch through NAT. An **address- and port-dependent**
NAT (once called "symmetric") picks a new outside port per destination, which breaks them.

</details>

```show
title: PAT keeps two laptops apart on one address
text: Two laptops happen to pick the same client port, 51734, and talk to the same server.
simplifies: Outside ports are numbered 40001 upward for clarity; real routers pick them more freely.
stage:
  nodes:
    l10: {at: [40, 40], kind: host, label: 192.168.1.10}
    l11: {at: [40, 220], kind: host, label: 192.168.1.11}
    rtr: {at: [260, 130], label: router}
    server: {at: [480, 130], kind: host, label: 198.51.100.7}
  links: [l10-rtr, l11-rtr, {a: rtr, b: server, a_if: outside}]
tables:
  "router: PAT table":
    columns: [inside, outside, remote]
    rows: []
simulate:
  - caption: Laptop .10 sends from port 51734. The router rewrites it to 203.0.113.5 port 40001.
    send:
      - {from: l10, to: rtr, label: "src .10:51734", color: "#e8590c"}
      - {from: rtr, to: server, label: "src 203.0.113.5:40001", color: "#e8590c", at: 0.8}
    tables: {"router: PAT table": {set: [["192.168.1.10:51734", "203.0.113.5:40001", "198.51.100.7:443"]]}}
  - caption: Laptop .11 also uses port 51734. Same public address, but the router gives it outside port 40002.
    send:
      - {from: l11, to: rtr, label: "src .11:51734", color: "#e8590c"}
      - {from: rtr, to: server, label: "src 203.0.113.5:40002", color: "#e8590c", at: 0.8}
    tables: {"router: PAT table": {set: [["192.168.1.11:51734", "203.0.113.5:40002", "198.51.100.7:443"]]}}
  - caption: The replies arrive for ports 40001 and 40002. The outside port alone tells the router which laptop each belongs to.
    send:
      - {path: [server, rtr, l10], label: "dst :40001 → .10", color: "#c2255c"}
      - {path: [server, rtr, l11], label: "dst :40002 → .11", color: "#c2255c", at: 0.5}
```

```quiz
question: "Two laptops behind one public address use the same client port to reach the same server. What keeps their replies apart?"
choices:
  - text: "PAT gives each conversation its own outside port, and the table maps each port back to its laptop"
    correct: true
    why: "With the address and remote side identical, the outside port is the only thing that differs, so the router makes sure it does."
  - text: "The server sends each reply to the laptop's private address"
    why: "The server only ever sees 203.0.113.5; private addresses never reach it."
  - text: "The replies are broadcast inside and each laptop keeps its own"
    why: "Replies are translated and delivered to one inside host each, never broadcast."
```

```mermaid
sequenceDiagram
  participant L as laptop 192.168.1.10
  participant R as router (PAT)
  participant S as server 198.51.100.7
  L->>R: from 192.168.1.10:51734
  R->>S: from 203.0.113.5:40001
  S->>R: to 203.0.113.5:40001
  R->>L: to 192.168.1.10:51734
```

## What NAT breaks

The table only gets a row when someone inside starts a conversation. A connection from the Internet
to `203.0.113.5` finds no row, so the router doesn't know which inside host it's for, and drops it.
That's why a server behind NAT needs a **static NAT** entry, or a **port forward**: a permanent row,
"anything arriving on port 443 goes to `192.168.1.20`".

**Static NAT** maps one whole inside address to one whole outside address, both ways, for every
port. A **port forward** (static PAT) maps only one outside port, so one public address can serve a
web server on 443 and a mail server on 25 at two different inside hosts.

```show
title: Inbound traffic finds no row, until a port forward adds one
text: Someone on the Internet tries to reach a web server inside, at 192.168.1.20.
simplifies: The client on the Internet is drawn as one host; the reply and its translation aren't shown.
stage:
  nodes:
    web: {at: [40, 130], kind: host, label: 192.168.1.20}
    rtr: {at: [260, 130], label: router}
    user: {at: [480, 130], kind: host, label: Internet user}
  links: [web-rtr, {a: rtr, b: user, a_if: outside}]
tables:
  "router: translations":
    columns: [inside, outside, kind]
    rows: []
simulate:
  - caption: A connection arrives for 203.0.113.5 port 443. Nobody inside started it, so the table has no row and the router can't tell which host it's for. It drops it.
    send: [{from: user, to: rtr, label: "dst 203.0.113.5:443", color: "#e8590c", drop: no NAT row}]
  - caption: The engineer adds a port forward, a permanent row that says port 443 on the outside goes to 192.168.1.20.
    tables: {"router: translations": {set: [["192.168.1.20:443", "203.0.113.5:443", "static (port forward)"]]}}
  - caption: The same connection now matches the static row and is passed in to the web server.
    send:
      - {from: user, to: rtr, label: "dst 203.0.113.5:443", color: "#e8590c"}
      - {from: rtr, to: web, label: "dst 192.168.1.20:443", color: "#e8590c", at: 0.8}
```

NAT also hides who did what. A complaint about `203.0.113.5` at 14:02 could be any of a hundred
laptops, unless the router logged its translations, and logged them with the right time.

<details class="deeper"><summary>Going deeper: protocols that carry addresses inside the payload</summary>

NAT rewrites the IP and TCP/UDP headers, but some protocols also write an address *inside* their
messages. The classic case is the File Transfer Protocol (FTP): in active mode the client sends a
`PORT 192,168,1,10,200,15` command telling the server which address and port to connect back to.
The server sees a private address it can't reach. Voice signalling (the Session Initiation
Protocol, SIP) and older IPsec have the same problem.

Routers fix this with an **Application Layer Gateway (ALG)**, a helper that reads the payload,
rewrites the embedded address, and pre-creates the row for the expected return connection. Linux
does it with the `nf_conntrack_ftp` and `nf_nat_ftp` modules. ALGs only work on plain text. Once
the control channel is encrypted (FTP or SIP inside Transport Layer Security, TLS), the router
can't see the address. That is one reason modern protocols avoid embedding addresses at all.

Changing a checksum is part of every rewrite. The IPv4 header checksum covers the address, and the
TCP and UDP checksums cover a **pseudo-header** that includes both addresses, so NAT must update
all of them. It does so incrementally (RFC 1624) rather than recomputing over the whole packet.

</details>

```quiz
question: "Why can't someone on the Internet open a connection to a laptop behind PAT, without any extra setup?"
choices:
  - text: "PAT rows are only made by traffic going out, so an incoming connection matches no row and is dropped"
    correct: true
    why: "The router has no way to know which inside host a fresh inbound packet is for. A static NAT entry or port forward supplies that row."
  - text: "Private addresses refuse incoming TCP"
    why: "Hosts with private addresses accept connections fine; the packet just never gets past the router."
  - text: "An access control list on the router blocks it"
    why: "No access control list is needed for this: the missing translation alone stops it."
```

## Filtering traffic: ACLs

An **Access Control List (ACL)** is an ordered list of rules, each saying "permit" or "deny" for
traffic that matches it. A rule can match on the source and destination addresses, the protocol,
and the ports. A router applies an ACL to an interface, in one direction: traffic coming **in**, or
traffic going **out**.

The router reads the list from the top and stops at the **first** rule that matches. Order matters:
a broad rule above a narrow one **shadows** it, and the narrow rule never runs. And at the bottom of
every list sits an invisible rule, the **implicit deny**: anything that matched nothing is dropped.

```mermaid
flowchart TD
  P["packet"] --> R1{"rule 10:<br/>matches?"}
  R1 -- yes --> A1["permit or deny,<br/>and stop"]
  R1 -- no --> R2{"rule 20:<br/>matches?"}
  R2 -- yes --> A2["permit or deny,<br/>and stop"]
  R2 -- no --> D["no match:<br/>implicit deny"]
```

| Rule | Action | Matches |
|---|---|---|
| 10 | permit | TCP from anywhere to `192.168.20.10` port 443 |
| 20 | deny | anything from `10.0.0.0/8` |
| 30 | permit | anything from `192.168.10.0/24` |
| (hidden) | deny | everything else |

It's like a guest list at a door, read from the top. The first line with your name decides; if
your name isn't there at all, you don't get in.

<details class="deeper"><summary>Going deeper: what an ACL rule can match, and where it lives in the router</summary>

A rule is a set of conditions that must *all* be true. The usual fields are:

| Field | Header and size | Example |
|---|---|---|
| Source and destination address | IPv4 header, 32 bits each | `10.0.0.0/8` matches the first 8 bits |
| Protocol | IPv4 header, 8 bits | 6 = TCP, 17 = UDP, 1 = ICMP |
| Source and destination port | TCP/UDP header, 16 bits each | `eq 443`, `range 1024 65535` |
| TCP flags | TCP header, 8 flag bits | `established` = acknowledgement (ACK) or reset (RST) set |
| ICMP type and code | ICMP header, 8 bits each | type 8 = echo request |
| Differentiated Services Code Point (DSCP) | IPv4 header, 6 bits | `46` = voice |

Addresses are matched with a prefix length (`/8`) on most modern platforms; classic Cisco IOS (Internetwork Operating System) uses a
**wildcard mask**, the inverse (`0.255.255.255`), where a 0 bit must match and a 1 bit is "don't care".

**Fragments** are a trap. Only the first fragment of a packet carries the TCP or UDP header, so a
rule that matches a port can't judge the later fragments. Platforms either let non-first fragments
through on the address match alone, or offer a "fragment" match so you can decide explicitly.

**Where the list runs.** On a hardware router, ACLs are compiled into Ternary Content-Addressable
Memory (TCAM), a memory that compares a packet against every rule at once, so a long list costs no extra
time per packet. TCAM is small, though, and a list too big to fit can't be installed as it
stands. On a Linux router, the kernel's netfilter checks rules one by one in order. So there, a
very long list costs central processing unit (CPU) time for every packet.

</details>

```show
title: First match wins, then the implicit deny
text: Three packets meet the ACL from the table above, applied inbound on the router's interface facing the senders.
simplifies: Each packet is checked against the four rules in one step; the senders are drawn as three hosts.
stage:
  nodes:
    a: {at: [40, 30], kind: host, label: 172.16.0.9}
    b: {at: [40, 130], kind: host, label: 10.1.1.5}
    c: {at: [40, 230], kind: host, label: 192.168.10.7}
    rtr: {at: [260, 130], label: router}
    srv: {at: [480, 130], kind: host, label: 192.168.20.10}
  links: [a-rtr, b-rtr, c-rtr, rtr-srv]
tables:
  "router: which rule decided":
    columns: [packet, rule, action]
    rows: []
simulate:
  - caption: "172.16.0.9 sends TCP to 192.168.20.10 port 443. Rule 10 matches first, so it's permitted and the router stops reading."
    send: [{path: [a, rtr, srv], label: "TCP :443", color: "#e8590c"}]
    tables: {"router: which rule decided": {set: [["172.16.0.9 → .20.10:443", 10, permit]]}}
  - caption: "10.1.1.5 sends a ping to the same server. Rule 10 doesn't match (not TCP 443); rule 20 matches 10.0.0.0/8 and denies it."
    send: [{path: [b, rtr, srv], label: ping, color: "#e8590c", drop: "rule 20 deny"}]
    tables: {"router: which rule decided": {set: [["10.1.1.5 ping", 20, deny]]}}
  - caption: "172.16.0.9 sends a ping. It matches none of rules 10, 20 or 30, so the hidden last rule, the implicit deny, drops it."
    send: [{path: [a, rtr, srv], label: ping, color: "#e8590c", drop: implicit deny}]
    tables: {"router: which rule decided": {set: [["172.16.0.9 ping", "(hidden)", deny]]}}
```

```quiz
question: "A list says: rule 10 permit anything from 10.0.0.0/8; rule 20 deny anything from 10.1.1.5. What happens to traffic from 10.1.1.5?"
choices:
  - text: "It's permitted: rule 10 matches first and the router stops reading, so rule 20 is shadowed"
    correct: true
    why: "ACLs are first match. A narrow deny must sit above the broad permit that covers it."
  - text: "It's denied, because the more specific rule wins"
    why: "Routes use longest match; ACLs don't. Order is all that counts."
  - text: "It's denied by the implicit deny"
    why: "The implicit deny only catches traffic that matched no rule; this matched rule 10."
```

## Stateless and stateful

A plain ACL is **stateless**: it judges every packet on its own, with no memory. That makes return
traffic awkward. If inside hosts may browse the web, the replies coming back in must be permitted
too, and a stateless list can only guess which packets are replies.

A **stateful** filter, the heart of every firewall, remembers each conversation that was let out,
and lets in only packets that belong to one. A reply from the web server is allowed; the same
packet arriving out of nowhere isn't. Routers usually run stateless lists; firewalls and Linux hosts
run stateful ones.

**How a stateless list copes.** It permits "replies" by looking at the header: for TCP, a packet
with the ACK flag set (Cisco calls this `established`) can't be the opening synchronise (SYN) of a
new connection, so letting ACK packets in blocks new inbound connections while allowing replies. A
stranger can still send a packet with ACK set; the inside host just answers with a reset. For UDP
there is no flag to look at, so a stateless list must open the whole port range.

**How a stateful filter remembers.** It keeps a **connection table**: one entry per conversation,
holding the 5-tuple (protocol, both addresses, both ports) and a state such as *new* or
*established*. A packet that matches an entry, in either direction, is let through without reading
the rule list again.

```show
title: Stateless guesses, stateful remembers
text: An inside host browses a web server. Then a packet that looks like a reply arrives out of nowhere.
simplifies: One TCP conversation, shown as one request and one reply; the firewall's table is cut down to the fields that matter.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: inside 192.168.10.7}
    fw: {at: [260, 130], label: stateful filter}
    web: {at: [480, 40], kind: host, label: web 198.51.100.7}
    atk: {at: [480, 220], kind: host, label: stranger}
  links: [pc-fw, fw-web, fw-atk]
tables:
  "filter: conversations it let out":
    columns: [inside, remote]
    rows: []
simulate:
  - caption: The inside host opens a connection to the web server. The filter lets it out and remembers the conversation.
    send: [{path: [pc, fw, web], label: "SYN :443", color: "#e8590c"}]
    tables: {"filter: conversations it let out": {set: [["192.168.10.7:51000", "198.51.100.7:443"]]}}
  - caption: The reply belongs to a remembered conversation, so it's let in.
    send: [{path: [web, fw, pc], label: "reply from :443", color: "#c2255c"}]
  - caption: A stranger sends a packet dressed as a web reply, source port 443. A stateless list allowing replies from port 443 would let it in; the stateful filter finds no matching conversation and drops it.
    send: [{path: [atk, fw, pc], label: "fake reply from :443", color: "#c92a2a", drop: no conversation}]
```

```quiz
question: "Why is return traffic awkward for a stateless ACL?"
choices:
  - text: "It judges each packet alone, so it can only guess from addresses and ports which packets are replies"
    correct: true
    why: "With no memory of what was let out, it must permit anything that looks like a reply, which a stranger can fake."
  - text: "Stateless ACLs can't match ports"
    why: "They match ports fine; what they lack is memory of conversations."
  - text: "Stateless ACLs only work outbound"
    why: "They can be applied in either direction; direction isn't the problem."
```

## Logging in safely: SSH

Every device has to be managed: someone logs in to change it or look at it. The old way, Telnet,
sends everything in plain text, passwords included, so anyone on the path can read them. **Secure
Shell (SSH)** encrypts the whole session and proves the device is the one you meant to reach. Files
travel the same safe way, with the Secure Copy Protocol (SCP) or the SSH File Transfer Protocol
(SFTP).

<details class="deeper"><summary>Going deeper: the three layers of SSH</summary>

SSH version 2 (RFC 4251) runs over TCP port 22 and is built in three layers:

1. **Transport (RFC 4253).** The two ends swap version strings (`SSH-2.0-OpenSSH_9.6`), list the
   algorithms they support, and run a **key exchange**, a Diffie-Hellman exchange such as
   `curve25519-sha256`. Recent OpenSSH prefers a hybrid with a post-quantum method:
   `sntrup761x25519-sha512@openssh.com` in OpenSSH 9.0 to 9.9 (such as the 9.6 above), and
   `mlkem768x25519-sha256` since OpenSSH 10.0. Both sides end up with the same secret without ever sending it.
   The server signs the exchange with its **host key**; the client checks that key against its
   `known_hosts` file. A changed host key is the warning `REMOTE HOST IDENTIFICATION HAS CHANGED`,
   which means either a rebuilt device or someone in the middle.
2. **User authentication (RFC 4252).** Inside the encrypted tunnel, the user proves who they are:
   by password, or by **public key**, where the client signs a challenge with a private key the
   server never sees.
3. **Connection (RFC 4254).** One encrypted tunnel carries many **channels**: an interactive shell,
   a file transfer (SFTP is a subsystem on a channel), or a forwarded port.

SSH version 1 had design flaws and is obsolete; every device should refuse it.

</details>

```show
title: Telnet versus SSH on the same path
text: An engineer logs in to a router while someone captures on a switch port in between.
simplifies: The SSH key exchange is shown as one step; the password is the only secret drawn.
stage:
  nodes:
    eng: {at: [40, 130], kind: host, label: engineer}
    sw: {at: [250, 130], kind: switch}
    rtr: {at: [460, 130], label: router}
    spy: {at: [250, 240], kind: host, label: capture}
  links: [eng-sw, sw-rtr, sw-spy]
simulate:
  - caption: With Telnet, the username and password cross the wire as plain text. Anyone who captures the traffic can read them.
    send:
      - {path: [eng, sw, rtr], label: "telnet: password hunter2", color: "#c92a2a"}
      - {path: [eng, sw, spy], label: "copy: hunter2", color: "#c92a2a", at: 0.4}
  - caption: With SSH, the two ends first agree on encryption keys, and the router proves it's the device the engineer meant to reach.
    send:
      - {path: [eng, sw, rtr], label: SSH key exchange, color: "#1c7ed6"}
      - {path: [rtr, sw, eng], label: host key proof, color: "#1c7ed6", at: 1.4}
  - caption: Everything after that is encrypted. The capture sees only scrambled bytes.
    send:
      - {path: [eng, sw, rtr], label: "SSH: encrypted", color: "#2b8a3e"}
      - {path: [eng, sw, spy], label: "copy: unreadable", color: "#2b8a3e", at: 0.4}
```

```quiz
question: "What does SSH give you that Telnet doesn't?"
choices:
  - text: "An encrypted session, and proof that the device is the one you meant to reach"
    correct: true
    why: "SSH encrypts everything, passwords included, and checks the server's host key."
  - text: "Faster typing on slow links"
    why: "SSH adds a little overhead; the point is security, not speed."
  - text: "Automatic logins without a password"
    why: "Keys can replace passwords, but that's a feature on top; Telnet's problem is plain text."
```

## Who are you, and what may you do? AAA

A username and password stored on each device, a **local user**, works for one box. With five
hundred boxes, adding a new engineer or removing one who left means five hundred changes.
**Authentication, Authorisation and Accounting (AAA)** moves those decisions to a central server:

- **Authentication:** who are you? Check the password once, centrally.
- **Authorisation:** what may you do? Look at everything, or change it too?
- **Accounting:** what did you do? A record of each login and command.

Two protocols carry the questions to the server. The **Remote Authentication Dial-In User Service
(RADIUS)** is the common one, also used for Wi-Fi and remote-access logins. The **Terminal Access Controller
Access-Control System Plus (TACACS+)** was built for device logins and can approve each command
separately.

If the server can't be reached, nobody could log in, including the engineer sent to fix it. So
devices keep a **fallback**: a local emergency account that only works when AAA is down.

<details class="deeper"><summary>Going deeper: RADIUS and TACACS+ side by side</summary>

| | RADIUS | TACACS+ |
|---|---|---|
| Standard | RFC 2865 (authentication), RFC 2866 (accounting) | RFC 8907 (2020, documenting the Cisco protocol) |
| Transport | UDP 1812 and 1813 (old servers: 1645/1646) | TCP 49 |
| What's hidden | only the password attribute, obscured with the shared secret | the whole message body |
| Authentication and authorisation | one reply does both | separate exchanges, so each command can be authorised |
| Typical use | Wi-Fi, virtual private network (VPN) and network access; device logins too | device administration |

Both rely on a **shared secret** configured on the device and the server. A wrong secret is a
common fault. With RADIUS the server decodes the password wrongly and rejects it, and the device
can't verify the server's reply, which RFC 2865 says it must silently discard; on the device it can
look like a server that never answers.

**The fallback rule.** On Cisco IOS, and on most devices that copy its model, a device tries the
next method in its list only when the server is *unreachable* (a timeout or an error). A server
that answers "reject" is final: the device does not then try the local account. That's
deliberate. Otherwise anyone could log in with a stale local password just by guessing wrong on
purpose.

</details>

```show
title: A central login, and the fallback when AAA is down
text: An engineer logs in to a router that asks a central AAA server.
simplifies: The protocol (RADIUS or TACACS+) is drawn as plain questions and answers.
stage:
  nodes:
    eng: {at: [40, 130], kind: host, label: engineer}
    rtr: {at: [260, 130], label: router}
    aaa: {at: [480, 130], kind: host, label: AAA server}
  links: [eng-rtr, rtr-aaa]
simulate:
  - caption: alex logs in. The router doesn't check the password itself; it asks the AAA server (authentication) and what alex may do (authorisation).
    send:
      - {from: eng, to: rtr, label: login alex, color: "#e8590c"}
      - {from: rtr, to: aaa, label: "alex's password ok?", color: "#1c7ed6", at: 0.8}
      - {from: aaa, to: rtr, label: "yes, may configure", color: "#2b8a3e", at: 1.6}
  - caption: The router lets alex in and records the login on the server (accounting).
    send:
      - {from: rtr, to: eng, label: welcome, color: "#c2255c"}
      - {from: rtr, to: aaa, label: "alex in at 09:14", color: "#1c7ed6", at: 0.4}
  - caption: The AAA server goes down. The router's question gets no answer, so it falls back to its local emergency account, which an engineer can still use.
    links: {rtr:aaa: down}
    send: [{from: rtr, to: aaa, label: "password ok?", color: "#1c7ed6", drop: AAA unreachable}]
    ports: {rtr:eng: {text: local fallback, tone: warn}}
```

```quiz
question: "An engineer leaves the company. With AAA, how many devices must you change to remove their access?"
choices:
  - text: "One: their account on the central AAA server"
    correct: true
    why: "Every device asks the AAA server, so removing the account there removes it everywhere at once."
  - text: "Every device, one by one"
    why: "That's the local-user problem AAA solves."
  - text: "None, the account expires by itself"
    why: "Accounts don't expire unless someone sets that up; removing it centrally is one change."
```

```mermaid
sequenceDiagram
  participant E as engineer
  participant R as router
  participant A as AAA server
  E->>R: log in as alex
  R->>A: is alex's password right?
  A->>R: yes, may change config
  R->>E: welcome
  R->>A: alex logged in at 09:14
```

## Keeping time: NTP

Logs from twenty devices are only useful if their clocks agree. If one router is four minutes slow,
its "link down" appears after the outage it caused, and you chase the wrong box. Certificates and
some logins also fail when a clock is far off.

The **Network Time Protocol (NTP)** keeps clocks in step by asking a time server, and correcting for
how long the question took to travel. Servers are arranged in **strata**: stratum 1 is wired to an
atomic or satellite clock, stratum 2 asks stratum 1, and so on. Devices are normally set to the same
time zone, or to universal time, so their logs line up.

NTP uses UDP port 123. A client asks every 64 seconds at first. Once its clock is steady, it backs
off to every 1,024 seconds (about 17 minutes). It **slews** small errors: it runs the clock
slightly fast or slow until it catches up, so time never jumps backwards. Only a large error is
**stepped**, which means set in one jump (over 128 ms in the reference `ntpd`). A clock that has
never synchronised reports stratum 16, which means "don't trust me".

```show
title: NTP corrects for the trip
text: A router asks a stratum 2 time server, which itself follows a stratum 1 server.
simplifies: The four timestamps are rounded to whole milliseconds, and the network delay is assumed to be the same each way.
stage:
  nodes:
    rtr: {at: [40, 130], label: router}
    s2: {at: [260, 130], kind: host, label: stratum 2}
    s1: {at: [480, 130], kind: host, label: stratum 1 (GPS)}
  links: [rtr-s2, s2-s1]
tables:
  "router: one NTP exchange":
    columns: [timestamp, value]
    rows: []
simulate:
  - caption: The stratum 2 server has already set its clock by asking stratum 1, which is wired to a satellite clock.
    send:
      - {from: s2, to: s1, label: "time?", color: "#1c7ed6"}
      - {from: s1, to: s2, label: time, color: "#2b8a3e", at: 0.8}
  - caption: The router sends a request at its own time t1 = 100 ms. The server notes t2 = 350 ms when it arrives and t3 = 351 ms when it answers.
    send: [{from: rtr, to: s2, label: "t1 = 100", color: "#1c7ed6"}]
    tables: {"router: one NTP exchange": {set: [[t1 sent, 100], [t2 received, 350], [t3 answered, 351]]}}
  - caption: The answer arrives at the router's t4 = 121 ms. The round trip took (121 − 100) − (351 − 350) = 20 ms, so about 10 ms each way.
    send: [{from: s2, to: rtr, label: "t2, t3", color: "#2b8a3e"}]
    tables: {"router: one NTP exchange": {set: [[t4 arrived, 121], [delay, 20 ms]]}}
  - caption: "Offset = ((t2 − t1) + (t3 − t4)) ÷ 2 = (250 + 230) ÷ 2 = 240 ms. The router's clock is 240 ms slow, and NTP steers it forward. The router is now stratum 3."
    tables: {"router: one NTP exchange": {set: [[offset, "+240 ms"]]}}
```

```quiz
question: "Why does NTP measure the round trip instead of just reading the server's time from the reply?"
choices:
  - text: "The reply spends time travelling; without correcting for that, the client would set itself behind by the trip"
    correct: true
    why: "NTP uses the four timestamps to work out the delay and remove it, assuming the trip takes the same time each way."
  - text: "To check the server is still alive"
    why: "Any reply proves that; the timestamps are there to correct for travel time."
  - text: "To pick the fastest stratum"
    why: "Delay helps choose between servers, but its main job is correcting the clock."
```

## Reporting events: syslog

When something happens on a device, a link going down or a login failing, it writes a message.
**Syslog** is the standard way to send those messages to a central log server, so you can search
one place instead of logging in to every box. Each message carries a **severity** from 0 to 7, and
a **facility** saying which part of the device it came from.

| Severity | Name | Example |
|---|---|---|
| 0 | emergency | the device is unusable |
| 1 | alert | act now: a database on the device is corrupt |
| 2 | critical | a power supply has failed |
| 3 | error | an interface's hardware fault |
| 4 | warning | an interface is dropping packets |
| 5 | notice | a link went down |
| 6 | informational | an engineer logged in |
| 7 | debug | step-by-step detail, only while fixing |

Lower is worse. A log server set to keep severity 4 and below keeps warnings and everything more
serious.

<details class="deeper"><summary>Going deeper: what a syslog message looks like on the wire</summary>

A syslog message starts with a **priority** value in angle brackets: facility × 8 + severity. A
link-down notice (severity 5) from facility `local7` (23) is `<189>`, since 23 × 8 + 5 = 189. The
modern format (RFC 5424) then carries a version, a full timestamp with time zone, the hostname,
the application name, a process id, a message id, optional structured data, and the text:

`<189>1 2026-12-06T09:14:03.120Z r1 kernel - - - e1-2 link down`

The older Berkeley Software Distribution (BSD) format (RFC 3164) is still common:
`<189>Dec  6 09:14:03 r1 kernel: e1-2 link down`. It has no year and no time zone. That is why
logs from devices in different zones don't line up.

Syslog traditionally travels as UDP port 514. There is no acknowledgement, so a message lost on a
congested link is gone, and the message is in clear text. When you need delivery and privacy,
RFC 5425 carries it over TLS on TCP port 6514.

</details>

```show
title: Severity decides what the log server keeps
text: A router sends three messages to a central log server that keeps severity 4 (warning) and below.
simplifies: The log server's filter is drawn as a drop; the facility field isn't shown.
stage:
  nodes:
    rtr: {at: [60, 130], label: router}
    log: {at: [440, 130], kind: host, label: log server}
  links: [rtr-log]
tables:
  "log server: kept":
    columns: [severity, message]
    rows: []
simulate:
  - caption: "A link goes down: severity 5, notice. That's higher than 4, so the server's filter discards it."
    send: [{from: rtr, to: log, label: "sev 5: link down", color: "#1c7ed6", drop: above 4}]
  - caption: "An interface starts dropping packets: severity 4, warning. Kept."
    send: [{from: rtr, to: log, label: "sev 4: drops", color: "#e8590c"}]
    tables: {"log server: kept": {set: [[4, interface dropping packets]]}}
  - caption: "A power supply fails: severity 2, critical. Lower is worse, so this is kept too."
    send: [{from: rtr, to: log, label: "sev 2: power supply", color: "#c92a2a"}]
    tables: {"log server: kept": {set: [[2, power supply failed]]}}
```

```quiz
question: "A log server keeps severity 3 and below. Does it keep a 'link went down' message at severity 5?"
choices:
  - text: "No: 5 is less serious than 3, and only 3, 2, 1 and 0 are kept"
    correct: true
    why: "Syslog severities run from 0 (worst) to 7 (debug). Keeping 3 and below keeps errors and anything worse."
  - text: "Yes: 5 is a bigger number, so it's more important"
    why: "It's the other way round: lower numbers are more serious."
  - text: "Yes: link messages are always kept"
    why: "The filter goes by severity only, whatever the message is about."
```

## Asking for numbers: SNMP

Syslog tells you when something happens. To draw a graph of traffic or temperature, a monitoring
system needs numbers, every minute. The **Simple Network Management Protocol (SNMP)** lets it ask:
a **get** reads one value, a **walk** reads a whole branch of them, and a **trap** is the device
speaking first, "my fan has stopped".

Each value has a numbered place in a tree, described in a **Management Information Base (MIB)**,
a published list of what can be asked. Interface counters, for example, have the same place on
every vendor. Newer devices describe their data with Yet Another Next Generation (YANG) models
instead, which the automation module uses.

SNMP versions 1 and 2c "protect" access with a **community string**, a shared word such as
`public`, sent in clear text in every request. SNMP version 3 replaces it with real user accounts,
message authentication and optional encryption.

```show
title: Get, walk and trap
text: A monitoring server reads numbers from a router, and the router speaks up when something breaks.
simplifies: Object names are written in words instead of numbered MIB paths, and only two interfaces are walked.
stage:
  nodes:
    mon: {at: [60, 130], kind: host, label: monitoring server}
    rtr: {at: [440, 130], label: router}
  links: [mon-rtr]
tables:
  "monitoring server: values":
    columns: [object, value]
    rows: []
simulate:
  - caption: A get reads one value, here the bytes received on e1-1.
    send:
      - {from: mon, to: rtr, label: "get: bytes in e1-1", color: "#1c7ed6"}
      - {from: rtr, to: mon, label: "81,920,334", color: "#2b8a3e", at: 0.8}
    tables: {"monitoring server: values": {set: [[bytes in e1-1, "81,920,334"]]}}
  - caption: A walk reads a whole branch of the tree, one value after the next, such as every interface's status.
    send:
      - {from: mon, to: rtr, label: "walk: interface status", color: "#1c7ed6"}
      - {from: rtr, to: mon, label: "e1-1 up, e1-2 up …", color: "#2b8a3e", at: 0.8}
    tables: {"monitoring server: values": {set: [[status e1-1, up], [status e1-2, up]]}}
  - caption: Link e1-2 fails. The router doesn't wait to be asked; it sends a trap straight away.
    send: [{from: rtr, to: mon, label: "trap: e1-2 down", color: "#c92a2a"}]
    tables: {"monitoring server: values": {set: [[status e1-2, "down (trap)"]]}}
```

```quiz
question: "You want a graph of an interface's traffic every minute, and an alert the moment a fan stops. Which SNMP operations fit?"
choices:
  - text: "Regular gets of the counter for the graph, and a trap from the device for the fan"
    correct: true
    why: "Polling gives numbers on a schedule; a trap lets the device speak first when something happens."
  - text: "A trap every minute for the counter"
    why: "Traps report events. Numbers for a graph are fetched by polling."
  - text: "A walk for the fan"
    why: "A walk would only find the fan stopped when you next asked; a trap tells you at once."
```

```mermaid
sequenceDiagram
  participant M as monitoring server
  participant R as router
  M->>R: get: bytes in on e1-1?
  R->>M: 81,920,334
  R->>M: trap: link e1-2 down
```

<details class="deeper"><summary>Going deeper: object identifiers, counters and ports</summary>

Every SNMP value has an **object identifier (OID)**, a path of numbers through the MIB tree. The
interface table lives at `1.3.6.1.2.1.2.2` (iso.org.dod.internet.mgmt.mib-2.interfaces.ifTable).
`ifInOctets`, bytes received, is column 10, and the last number is the interface index, so
`1.3.6.1.2.1.2.2.1.10.3` is bytes in on interface 3.

`ifInOctets` is a 32-bit counter: it wraps back to zero after 4,294,967,295 bytes, which a
10 Gb/s link fills in under four seconds. A graph polled every minute would be nonsense. The
`ifHCInOctets` object in `ifXTable` (RFC 2863) is a 64-bit "high-capacity" counter for that reason;
it needs SNMPv2c or later.

A monitoring system turns counters into rates: it reads the counter twice, subtracts, and divides
by the time between reads. That's why a counter reset (a reboot) shows as a spike or a gap.

The agent on the device listens on UDP port 161; traps go to the manager on UDP port 162. A trap
is never acknowledged; an **inform** (SNMPv2c and later) is a trap the manager must acknowledge.

</details>

## Seen in a running lab

In `services-nat`, the office router `edge` translates the office network (`192.168.1.0/24`) to its one
public address, `203.0.113.2`, once the lab's first task is done. The web server outside answers
every request with the address and port it saw. pc1 (`192.168.1.10`) and pc2 (`192.168.1.11`) each
fetch a page. Edge's connection tracking table (the stateful connection table from above) then
holds one row per conversation:

```text
pc1# curl -s -m 3 http://198.51.100.10:8000/
you are 203.0.113.2 port 59030
pc2# curl -s -m 3 http://198.51.100.10:8000/
you are 203.0.113.2 port 51514
edge# conntrack -L -p tcp
tcp      6 119 TIME_WAIT src=192.168.1.11 dst=198.51.100.10 sport=51514 dport=8000 src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=51514 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=192.168.1.10 dst=198.51.100.10 sport=59030 dport=8000 src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=59030 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 2 flow entries have been shown.
```

The server saw both PCs as the same address, `203.0.113.2`, told apart only by port. Each row holds
the conversation twice: first as the PC sent it (`src=192.168.1.11 ... sport=51514`), then as edge
expects the reply (`dst=203.0.113.2 ... dport=51514`). Here edge kept each PC's own source port,
because no other conversation was using it; Linux rewrites the port only when two conversations
would otherwise collide, as in the table above. `TIME_WAIT` and `119` say both connections have
already closed and the rows will be forgotten in two minutes.

## Check your understanding

1. Two laptops behind one public address both talk to the same web server, from the same client
   port. How does the router tell the replies apart?

   <details class="deeper"><summary>Answer</summary>

   PAT gives each conversation its own outside port on the public address. Replies come back to
   different ports, and the translation table maps each one to its laptop.

   </details>

2. An ACL's first rule permits anything from `10.0.0.0/8`, and its second denies `10.1.1.5`. Is
   traffic from `10.1.1.5` blocked?

   <details class="deeper"><summary>Answer</summary>

   No. The first rule already matches it, and the router stops reading there. The deny is
   shadowed; it would have to come first.

   </details>

3. The AAA server is down for maintenance. Can an engineer still log in to a router?

   <details class="deeper"><summary>Answer</summary>

   Only if the router has a local fallback account, which works while AAA can't be reached.
   Without one, nobody gets in.

   </details>

4. Two routers' logs show a link going down on one a minute after a crash on the other, but the
   crash was caused by the link. What's the first thing to check?

   <details class="deeper"><summary>Answer</summary>

   The clocks. If the routers aren't both synchronised with NTP, their timestamps can't be
   compared, and the order of events in the logs can be wrong.

   </details>

## Where you'll see this

- `services-nat`: inside and outside, static NAT, PAT and the translation table, and what breaks.
- `services-acls`: rule order, the implicit deny, matching on addresses and ports, stateless and
  stateful, and where to apply a list.
- `services-device-management`: SSH and file copies, local users and AAA, NTP.
- `services-logging-snmp`: syslog severities and facilities, central logging, SNMP get, walk and
  traps, MIBs and YANG.
- `services-ptp`: precise time with the Precision Time Protocol (PTP), the grandmaster, the offset sums, and clocks in the path.
- `services-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 3022](https://www.rfc-editor.org/rfc/rfc3022): traditional NAT and NAPT
- [RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787#section-4.3) and [§4.1](https://www.rfc-editor.org/rfc/rfc4787#section-4.1): UDP mapping timeouts and endpoint-independent mapping
- [RFC 5382 §5](https://www.rfc-editor.org/rfc/rfc5382#section-5): TCP mapping timeout (2 h 4 min)
- [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624): incremental checksum update
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): conntrack timeouts
- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251), [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253): SSH architecture and transport
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865) and [§4.2](https://www.rfc-editor.org/rfc/rfc2865#section-4.2), [RFC 8907](https://www.rfc-editor.org/rfc/rfc8907): RADIUS and TACACS+; RADIUS replies with a bad Response Authenticator are silently discarded
- [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905): NTPv4, the four timestamps, stratum 16
- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424#section-6.2.1), [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425): syslog priority, facilities and severities; syslog over TLS
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863): IF-MIB, `ifHCInOctets`
- [RFC 2866](https://www.rfc-editor.org/rfc/rfc2866): RADIUS accounting
- [Cisco IOS, Configuring Authentication](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_usr_aaa/configuration/15-0sy/sec-cfg-authentifcn.html): the next method is tried only when the previous one gives no response
- [ssh_config(5)](https://man.openbsd.org/ssh_config): OpenSSH's default `KexAlgorithms` list
- [OpenSSH 10.0 release notes](https://www.openssh.org/txt/release-10.0): `mlkem768x25519-sha256` becomes the default key agreement
- [ntpd documentation](https://www.ntp.org/documentation/4.2.8-series/ntpd/) and [poll process](https://www.ntp.org/documentation/4.2.8-series/poll/): the 128 ms step threshold, 64 s and 1,024 s poll defaults
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164): the BSD syslog format
- [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416) and [RFC 3417](https://www.rfc-editor.org/rfc/rfc3417): SNMP operations and UDP ports 161/162
- [Linux nf_nat_core.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_nat_core.c): the port classes a NAT picks from
