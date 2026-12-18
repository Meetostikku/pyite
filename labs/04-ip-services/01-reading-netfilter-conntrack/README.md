# Inside a Linux router: hooks, NAT and connection tracking

Most of the routers in this module's labs are FRR on Linux. FRR works out routes; the Linux kernel
underneath forwards the packets, and it's the kernel that translates addresses and filters traffic.
The same kernel machinery runs inside most home routers, many firewalls and every Linux server, so
it's worth knowing how it fits together. This lesson has no commands; the labs have plenty.

## A router that remembers

A plain router has no memory. Each packet arrives, the router looks up the destination, sends it on
and forgets it. That's enough to forward, but not enough for two things offices need:

- **Translation.** If the router rewrote a laptop's private address on the way out, it has to
  remember doing it, or the reply can't be rewritten back.
- **Filtering by conversation.** "Let the server room answer staff, but never start a conversation
  with them" needs the router to know whether a packet is an answer.

Both need the same memory: a list of every conversation passing through. Linux keeps exactly one
such list, the **connection tracking** table (**conntrack**), and both Network Address Translation
(NAT) and stateful filtering are built on it.

```quiz
question: "Why do NAT and stateful filtering both need the conntrack table?"
choices:
  - text: "Both must recognise a reply as belonging to a conversation that went out earlier"
    correct: true
    why: "NAT needs the row to undo its rewrite on the reply; a stateful filter needs it to know the packet is an answer."
  - text: "Both need to know the routing table"
    why: "Routing is separate. What they share is memory of conversations."
  - text: "conntrack makes packets faster"
    why: "It costs a little processing; its job is memory, not speed."
```

## Five places to stop a packet

**Netfilter** is the part of the Linux kernel that lets rules see packets. It offers five **hooks**,
fixed points on a packet's path where rules can run:

| Hook | When a packet reaches it | Typical use |
|---|---|---|
| **prerouting** | just after it arrives, before the routing decision | destination NAT |
| **input** | after routing, if the packet is for the router itself | protecting the router |
| **forward** | after routing, if the packet is passing through | filtering traffic between networks |
| **output** | when the router sends a packet of its own | filtering the router's own traffic |
| **postrouting** | just before it leaves by an interface | source NAT |

```mermaid
flowchart LR
  IN["arrives on<br/>an interface"] --> PRE["prerouting"]
  PRE --> RD{"routing decision:<br/>for me, or onward?"}
  RD -- "for me" --> INP["input"] --> LOCAL["the router's own<br/>programs"]
  RD -- "onward" --> FWD["forward"] --> POST["postrouting"]
  LOCAL --> OUTP["output"] --> RD2{"routing<br/>decision"} --> POST
  POST --> OUT["leaves by<br/>an interface"]
```

The order explains where each kind of rule must go. **Destination NAT** (DNAT) changes where a
packet is going, so it must happen in prerouting, before the routing decision reads the destination.
**Source NAT** (SNAT) needs to know which interface the packet will leave by, which only the routing
decision can say, so it waits until postrouting. A filter for traffic *through* the router goes on
forward; a filter protecting the router's own services, such as Secure Shell (SSH), goes on input.

```show
title: Which hooks a packet passes
text: Three packets reach the Linux router edge. Each table row is a hook it passed and what ran there.
simplifies: One NAT rule of each kind and no filter rules; conntrack's own lookup at prerouting is only mentioned.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: 192.168.1.10}
    edge: {at: [260, 130], label: edge (Linux)}
    web: {at: [480, 130], kind: host, label: 198.51.100.10}
  links:
    - {a: pc1, b: edge, b_if: inside}
    - {a: edge, b: web, a_if: outside, label: 203.0.113.2}
tables:
  "hooks passed":
    columns: [packet, hooks, NAT done]
    rows: []
simulate:
  - caption: pc1's packet for the web server is passing through. It meets prerouting, the routing decision says onward, so forward, then postrouting, where source NAT rewrites the source to 203.0.113.2 once the egress interface is known.
    send:
      - {from: pc1, to: edge, label: "src .1.10", color: "#e8590c", pdu: {proto: TCP SYN, Source: "192.168.1.10:40000", Destination: "198.51.100.10:8000"}}
      - {from: edge, to: web, label: "src 203.0.113.2", color: "#e8590c", at: 0.8, pdu: {proto: TCP SYN, Source: "203.0.113.2:40000", Destination: "198.51.100.10:8000"}, new: [Source]}
    tables: {"hooks passed": {set: [[pc1 → web, "prerouting, forward, postrouting", SNAT at postrouting]]}}
  - caption: An outside client connects to 203.0.113.2 port 443, which a DNAT rule sends to an inside server. The rewrite must happen in prerouting, before the routing decision reads the destination.
    send: [{from: web, to: edge, label: "dst 203.0.113.2:443", color: "#e8590c", pdu: {proto: TCP SYN, Destination: "203.0.113.2:443"}}]
    tables: {"hooks passed": {set: [[outside → :443, "prerouting (DNAT), forward, postrouting", DNAT at prerouting]]}}
  - caption: pc1 opens SSH to the router itself. The routing decision says "for me", so the packet goes to input, the place for rules protecting the router's own services.
    send: [{from: pc1, to: edge, label: "SSH dst edge", color: "#1c7ed6", pdu: {proto: TCP SYN, Destination: "192.168.1.1:22"}}]
    tables: {"hooks passed": {set: [[pc1 → edge SSH, "prerouting, input", none]]}}
```

```quiz
question: "Why must source NAT wait until postrouting?"
choices:
  - text: "It needs the egress interface, which only the routing decision can tell it"
    correct: true
    why: "SNAT (or masquerade) uses the address of the interface the packet leaves by, known only after routing."
  - text: "Because prerouting is reserved for filters"
    why: "Prerouting is where DNAT runs; filters mostly sit on input and forward."
  - text: "Because conntrack runs at postrouting"
    why: "conntrack looks packets up at prerouting (priority -200); SNAT waits for the routing decision."
```

```quiz
question: "You want to stop outsiders reaching SSH on the router itself. Which hook should the rule use?"
choices:
  - text: "input"
    correct: true
    why: "Packets addressed to the router go prerouting → input. Forward only sees traffic passing through."
  - text: "forward"
    why: "SSH to the router never reaches forward; it isn't passing through."
  - text: "postrouting"
    why: "Postrouting is for packets leaving by an interface; incoming SSH never gets there."
```

### Tables, chains and priorities

You don't write rules into a hook directly. With **nftables**, the tool these labs use:

- A **table** is a named container for your rules, in a **family**: `ip` (Internet Protocol
  version 4, IPv4), `ip6` (IPv6) or `inet` (both).
- A **chain** inside it is attached to one hook, with a **type** (`filter` or `nat`) and a
  **priority**, a number that orders chains on the same hook: lower runs first.
- **Rules** in a chain run top to bottom. A rule whose verdict is final (`accept`, `drop`, a NAT
  action) ends the chain for that packet.

The priority names you'll meet are fixed numbers: conntrack itself runs at `-200`, `dstnat` is
`-100`, `filter` is `0` and `srcnat` is `100`. So on prerouting, conntrack looks the packet up
first, then your DNAT chain runs. Several tables can hook the same point: in the labs, the
container runtime keeps a table `ip nat` of its own next to yours, and both run.

An `accept` ends only *your* chain. Another chain on the same hook still gets its turn, and any of
them can drop the packet. A `drop` is final everywhere.

<details class="deeper"><summary>Going deeper: nftables, iptables and what a rule compiles to</summary>

Linux has had several front ends over the same hooks. **iptables** (from 2001) has fixed tables
(`filter`, `nat`, `mangle`, `raw`) and fixed chains (`INPUT`, `FORWARD`, `PREROUTING` and so on),
one program per address family. **nftables** (kernel 3.13, 2014) lets you create your own tables
and chains, handles IPv4 and IPv6 in one `inet` table, and compiles each rule into bytecode for a
small virtual machine in the kernel. Most distributions now ship `iptables-nft`, which accepts the
old syntax but writes nftables rules underneath, so both views show the same hooks.

The full set of priority names, for reference: `raw` −300, conntrack −200, `mangle` −150,
`dstnat` −100, `filter` 0, `security` 50, `srcnat` 100. Conntrack's *confirmation* of a new row
runs last of all, at the very end of postrouting or input, so a packet dropped by any earlier
chain never leaves a confirmed row behind.

**Sets and maps.** A rule can match against a **set**, a hash table of addresses or ports, in one
lookup: `ip saddr @blocklist drop` costs about the same with ten entries or a million. That's how nftables
avoids the "long list, slow router" problem of rule-by-rule matching.

</details>

## The conntrack table

### A conversation, written twice

Conntrack names each conversation by its **5-tuple**: source and destination address, protocol, and
source and destination port. Internet Control Message Protocol (ICMP) messages have no ports, so
their type and an identifier stand in. Every row stores two tuples:

- the **original** tuple, as the first packet looked when it arrived;
- the **reply** tuple, what the answers are expected to look like.

With no NAT, the reply tuple is just the original turned round. When NAT is involved, the reply
tuple is where the translation lives:

```text
original: src=192.168.1.10 dst=198.51.100.10 sport=40000 dport=8000
reply:    src=198.51.100.10 dst=203.0.113.2  sport=8000  dport=40000
```

An answer arriving for `203.0.113.2:40000` matches the reply tuple, so the router knows it belongs
to this conversation and rewrites its destination back to `192.168.1.10`. A row also holds:

- a **timer**: seconds until the row is forgotten if nothing else is seen;
- flags such as `[ASSURED]` (seen both ways) or `[UNREPLIED]` (nothing back yet);
- for the Transmission Control Protocol (TCP), the connection's state.

<details class="deeper"><summary>Going deeper: reading a full conntrack row, field by field</summary>

The labs list rows with `conntrack -L`. A translated TCP row looks like this (one line, wrapped
here):

```text
tcp      6 431999 ESTABLISHED src=192.168.1.10 dst=198.51.100.10 sport=40000 dport=8000
         src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=40000 [ASSURED] mark=0 use=1
```

| Field | Meaning |
|---|---|
| `tcp 6` | the protocol name and its Internet Protocol (IP) protocol number |
| `431999` | seconds left on the timer; it resets to the state's full value on every packet |
| `ESTABLISHED` | the TCP state conntrack has followed (only for TCP) |
| first `src= dst= sport= dport=` | the original tuple |
| second `src= dst= sport= dport=` | the reply tuple; here `dst=203.0.113.2` shows source NAT |
| `[ASSURED]` | seen both ways; an assured row is the last to be evicted when the table is full |
| `[UNREPLIED]` | (not here) only one direction seen so far |
| `mark=0` | a 32-bit label rules can set and match (`ct mark`), used for policy routing |
| `use=1` | how many kernel references hold the row; you can ignore it |

**How you spot NAT in a row:** with no NAT, the reply tuple is the original turned round exactly.
Any difference is a translation. If the reply's *destination* differs from the original's source,
it's source NAT; if the reply's *source* differs from the original's destination, it's destination
NAT.

The table itself is a hash table keyed on the tuples, with `nf_conntrack_buckets` slots. Unless you
set it, the kernel sizes the bucket count from the machine's random access memory (RAM) at boot
(never fewer than 1,024; 262,144 on a 64-bit machine with more than 4 gigabytes), and `nf_conntrack_max`
defaults to the same number.

</details>

```mermaid
sequenceDiagram
  participant P as pc1 (.1.10)
  participant E as edge (conntrack)
  participant W as web (.100.10)
  P->>E: .1.10:40000 → .100.10:8000
  Note over E: New row (orig + reply tuples)<br/>reply expects dst 203.0.113.2:40000
  E->>W: 203.0.113.2:40000 → .100.10:8000
  W->>E: .100.10:8000 → 203.0.113.2:40000
  Note over E: Matches reply tuple<br/>rewrite dst → .1.10, set ASSURED
  E->>P: .100.10:8000 → .1.10:40000
  P->>E: Later packets
  Note over E: Rewrite from row, refresh timer
  E->>W: 203.0.113.2:40000 → .100.10:8000
```

### Where rows come from

Every packet that reaches prerouting (or output, for the router's own) is looked up in the table:

1. **A row exists.** The packet belongs to a known conversation. If the row records a translation,
   the packet is rewritten from the row. NAT rules are **not** read again.
2. **No row.** This is a new conversation. A provisional row is made, the NAT chains run (if any),
   and their decision is written into the reply tuple. The row becomes permanent, "confirmed", as
   the packet leaves the router. A packet dropped on the way never confirms its row.

That first point surprises people. NAT rules run for a connection's **first packet only**. Change a
NAT rule, and connections already open keep the old translation until their rows expire or are
deleted (`conntrack -D`). The troubleshooting labs lean on this.

```show
title: One row, two tuples, and a NAT rule that runs once
text: pc1 opens a connection to web through edge, which does source NAT. Then the NAT rule is changed mid-conversation.
simplifies: The handshake is cut to its first packet and the reply; timers and TCP states are left out (next cards).
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: 192.168.1.10}
    edge: {at: [260, 130], label: edge (conntrack)}
    web: {at: [480, 130], kind: host, label: 198.51.100.10}
  links:
    - {a: pc1, b: edge, b_if: inside}
    - {a: edge, b: web, a_if: outside}
tables:
  "edge: conntrack row":
    columns: [tuple, src, dst, sport, dport]
    rows: []
simulate:
  - caption: The first packet finds no row. A provisional row is made, the nat chain runs (snat to 203.0.113.2), and its decision goes into the reply tuple. The row is confirmed as the packet leaves.
    send:
      - {from: pc1, to: edge, label: first packet, color: "#e8590c", pdu: {proto: TCP SYN, Source: "192.168.1.10:40000", Destination: "198.51.100.10:8000"}}
      - {from: edge, to: web, label: translated, color: "#e8590c", at: 0.8, pdu: {proto: TCP SYN, Source: "203.0.113.2:40000", Destination: "198.51.100.10:8000"}, new: [Source]}
    tables: {"edge: conntrack row": {set: [[original, 192.168.1.10, 198.51.100.10, 40000, 8000], [reply, 198.51.100.10, 203.0.113.2, 8000, 40000]]}}
  - caption: The answer arrives for 203.0.113.2:40000. It matches the reply tuple, so edge rewrites its destination back to 192.168.1.10 and the row is marked ASSURED.
    send:
      - {from: web, to: edge, label: reply, color: "#c2255c", pdu: {proto: TCP SYN-ACK, Source: "198.51.100.10:8000", Destination: "203.0.113.2:40000"}}
      - {from: edge, to: pc1, label: un-translated, color: "#c2255c", at: 0.8, pdu: {proto: TCP SYN-ACK, Source: "198.51.100.10:8000", Destination: "192.168.1.10:40000"}, new: [Destination]}
  - caption: An engineer changes the NAT rule to snat to 203.0.113.9. pc1's next packet matches the existing row, so the NAT rules aren't read at all. It still leaves as 203.0.113.2.
    send:
      - {from: pc1, to: edge, label: later packet, color: "#e8590c"}
      - {from: edge, to: web, label: "still src 203.0.113.2", color: "#e8590c", at: 0.8}
    ports: {edge:outside: {text: old translation, tone: warn}}
  - caption: Only a new conversation, or this one after its row is deleted with conntrack -D, gets the new address.
    ports: {edge:outside: {text: "new rows: .9", tone: ok}}
```

```quiz
question: "A row reads original src=10.1.1.5 dst=192.0.2.9 sport=5000 dport=53, reply src=192.0.2.9 dst=203.0.113.7 sport=53 dport=5000. A UDP packet arrives from 192.0.2.9:53 to 203.0.113.7:5000. What happens?"
choices:
  - text: "It matches the reply tuple, so the router rewrites the destination to 10.1.1.5:5000 and forwards it"
    correct: true
    why: "The reply tuple is what answers are expected to look like; it also records the translation to undo."
  - text: "It's dropped as new, because nobody inside sent to 203.0.113.7"
    why: "203.0.113.7 is the router's own public address in the reply tuple, so the packet is expected."
  - text: "The NAT rules run again to decide"
    why: "NAT rules run only for a conversation's first packet; later packets are rewritten from the row."
```

### Each packet gets a state

Filters can ask conntrack how a packet relates to the table, with `ct state`:

| State | Meaning | Example |
|---|---|---|
| `new` | the packet started a row: the table had no conversation for it | a laptop's first synchronise (SYN) packet to a web server |
| `established` | it belongs to a row that has seen traffic both ways | the server's answer, with SYN and acknowledgement (ACK) set, and everything after |
| `related` | a new flow tied to an existing row | an ICMP "port unreachable" about a User Datagram Protocol (UDP) packet you sent |
| `invalid` | conntrack can't make sense of it | a TCP segment far outside the connection's window |

A **stateful filter** is then one short rule: accept `established` and `related`, drop the rest. It
lets every answer in, for TCP and the flag-less UDP alike, and nothing that starts from outside.

Two details catch people out:

- **A stray TCP ACK is `new`, not `invalid`.** By default Linux sets `nf_conntrack_tcp_loose` to
  `1`, which lets conntrack pick up a connection it joined halfway, after a reboot or a route
  change. So a lone ACK starts a fresh row. A filter that only drops `invalid` lets it through; one
  that only accepts `established` drops it.
- **`related` needs to know the protocol.** For an ICMP error, the kernel reads the original packet
  quoted inside the error and finds its row. For protocols that open a second connection, such as
  the File Transfer Protocol (FTP), a **helper** module must read the first connection's payload to
  expect the second. Since Linux 4.7, helpers are no longer attached automatically; you assign them
  with a rule.

<details class="deeper"><summary>Going deeper: what makes a packet invalid, and how related is found</summary>

`invalid` means conntrack's protocol tracker rejected the packet. For TCP, the tracker keeps each
direction's sequence-number window. That is the receive window of Request for Comments (RFC) 793,
now RFC 9293. It calls a packet invalid in three cases:

- its sequence or acknowledgement number is far outside the window;
- its flag combination is impossible (SYN together with FIN, the finish flag);
- its checksum is bad.

A middle box that silently changes sequence numbers produces invalid packets. So does a load
balancer that sends a reply from a different address. A common workaround is setting
`nf_conntrack_tcp_be_liberal = 1`, which makes the tracker stop judging the window.

For ICMP errors, `related` is found by reading the copy of the offending packet's IP header and
first 8 bytes that every ICMP error carries (RFC 792). Those bytes hold the ports, so the kernel can
rebuild the tuple and find the row. That's also how NAT rewrites the *inner* addresses of the error,
so the inside host recognises the error as being about its own packet.

For a protocol with a helper, the helper creates an **expectation**: a half-filled tuple ("a TCP
connection from 198.51.100.10 to 192.168.1.10 port 51000 is coming"). The first packet matching it
is `related` rather than `new`. You can list expectations with `conntrack -L expect`.

</details>

```show
title: Four packets, four ct states
text: edge runs a stateful filter, "accept established, related; drop the rest", on traffic coming in from outside.
simplifies: Each packet is judged on its own step; the UDP exchange behind the ICMP error is shown as one packet.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: inside 192.168.1.10}
    edge: {at: [260, 130], label: edge (filter)}
    web: {at: [480, 130], kind: host, label: outside 198.51.100.10}
  links: [pc1-edge, edge-web]
tables:
  "edge: ct state of each packet":
    columns: [packet, state, verdict]
    rows: []
simulate:
  - caption: pc1's first SYN to web starts a row, so it's new. Outbound new traffic is allowed.
    send: [{path: [pc1, edge, web], label: SYN, color: "#1c7ed6", pdu: {proto: TCP SYN, Flags: SYN, ct state: new}}]
    tables: {"edge: ct state of each packet": {set: [[pc1's SYN, new, accept (outbound)]]}}
  - caption: web's SYN-ACK belongs to that row and has now been seen both ways, so it's established and accepted.
    send: [{path: [web, edge, pc1], label: SYN-ACK, color: "#c2255c", pdu: {proto: TCP SYN-ACK, Flags: "SYN, ACK", ct state: established}}]
    tables: {"edge: ct state of each packet": {set: [[web's SYN-ACK, established, accept]]}}
  - caption: pc1 sends a UDP packet to a closed port; web answers with ICMP port unreachable. The kernel reads the quoted packet inside the error, finds pc1's row, and calls it related.
    send:
      - {path: [pc1, edge, web], label: "UDP :9999", color: "#e8590c"}
      - {path: [web, edge, pc1], label: port unreachable, color: "#c92a2a", at: 1.4, pdu: {proto: ICMP Dest Unreachable, Code: 3 (port), ct state: related}}
    tables: {"edge: ct state of each packet": {set: [[ICMP error, related, accept]]}}
  - caption: web sends a lone ACK nobody asked for. With nf_conntrack_tcp_loose = 1 it starts a fresh row, so it's new, not invalid. The filter accepts only established and related, so it's dropped.
    send: [{path: [web, edge, pc1], label: lone ACK, color: "#c92a2a", drop: "new: dropped", pdu: {proto: TCP ACK, Flags: ACK, ct state: new}}]
    tables: {"edge: ct state of each packet": {set: [[stray ACK, new, drop]]}}
```

```quiz
question: "A filter drops only ct state invalid from outside. What happens to a crafted lone TCP ACK?"
choices:
  - text: "It gets through: with tcp_loose on, conntrack calls it new, not invalid"
    correct: true
    why: "Linux picks up connections halfway by default, so a lone ACK starts a row. Only a rule that accepts established and drops the rest stops it."
  - text: "It's dropped as invalid"
    why: "That's the trap: it isn't invalid by default."
  - text: "It's accepted as established"
    why: "It's the first packet of its row, so it can't be established yet."
```

### TCP inside conntrack

For TCP, conntrack follows the handshake and the close, so it knows how long to keep each row:

```mermaid
stateDiagram-v2
  [*] --> SYN_SENT: SYN seen
  SYN_SENT --> SYN_RECV: SYN+ACK seen
  SYN_RECV --> ESTABLISHED: ACK seen
  ESTABLISHED --> FIN_WAIT: FIN seen
  FIN_WAIT --> TIME_WAIT: both FINs acknowledged
  ESTABLISHED --> CLOSE: RST seen
  TIME_WAIT --> [*]: timer expires
  CLOSE --> [*]: timer expires
```

The diagram leaves out a few side states (`CLOSE_WAIT`, `LAST_ACK`) that depend on which end
closes first. Each state has its own timer. The defaults on a current kernel:

| Row | Default timer |
|---|---|
| TCP `SYN_SENT` (no answer yet) | 120 s |
| TCP `ESTABLISHED` | 432,000 s (five days) |
| TCP `TIME_WAIT` | 120 s |
| TCP `CLOSE` (after a reset) | 10 s |
| UDP, one direction only | 30 s |
| UDP, seen both ways | 120 s |
| ICMP | 30 s |

UDP has no handshake and no close, so conntrack can only guess from silence. That's why a UDP
conversation that goes quiet loses its row after 30 or 120 seconds (see the table). It's also why
voice and chat apps behind NAT send small **keepalives**.

The timer resets on every packet, so these are *idle* timeouts: a five-day-old busy connection is
fine; one silent for five days is forgotten. A row stays `UNREPLIED` with the 30-second UDP timer
until a packet comes back. It moves to the 120-second "stream" timer only once traffic is still
flowing both ways more than two seconds after the row was created; a single question and answer
keeps the 30-second timer.

```show
title: A TCP row's state and timer
text: Watch edge's conntrack row for one TCP connection from open to close.
simplifies: The FIN exchange is shortened to two packets; CLOSE_WAIT and LAST_ACK aren't shown.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: 192.168.1.10}
    edge: {at: [260, 130], label: edge (conntrack)}
    web: {at: [480, 130], kind: host, label: 198.51.100.10}
  links: [pc1-edge, edge-web]
tables:
  "edge: the row":
    columns: [row, TCP state, timer]
    rows: []
simulate:
  - caption: The SYN is seen. The row is SYN_SENT with a 120-second timer; if nothing answers, it's forgotten after that.
    send: [{path: [pc1, edge, web], label: SYN, color: "#1c7ed6", pdu: {proto: TCP SYN, Flags: SYN}}]
    tables: {"edge: the row": {set: [[pc1 → web, SYN_SENT, 120 s]]}}
  - caption: The SYN-ACK and ACK complete the handshake. The row is ESTABLISHED, with a timer of five days.
    send:
      - {path: [web, edge, pc1], label: SYN-ACK, color: "#1c7ed6", pdu: {proto: TCP SYN-ACK, Flags: "SYN, ACK"}}
      - {path: [pc1, edge, web], label: ACK, color: "#1c7ed6", at: 1.4, pdu: {proto: TCP ACK, Flags: ACK}}
    tables: {"edge: the row": {set: [[pc1 → web, ESTABLISHED, "432,000 s"]]}}
  - caption: Both ends send FIN and acknowledge each other's. The row is TIME_WAIT for 120 seconds, then forgotten.
    send:
      - {path: [pc1, edge, web], label: FIN, color: "#c92a2a", pdu: {proto: TCP FIN, Flags: "FIN, ACK"}}
      - {path: [web, edge, pc1], label: FIN, color: "#c92a2a", at: 1.4, pdu: {proto: TCP FIN, Flags: "FIN, ACK"}}
    tables: {"edge: the row": {set: [[pc1 → web, TIME_WAIT, 120 s]]}}
  - caption: A UDP conversation has no handshake or close. Its row lives 30 seconds if only one way was seen, 120 once both were, and silence is the only end.
    tables: {"edge: the row": {set: [[pc1 → dns (UDP), seen both ways, 120 s]]}}
```

```quiz
question: "A phone behind NAT uses UDP and goes quiet for three minutes. Why does an incoming call then fail to reach it?"
choices:
  - text: "Its UDP row expired after 120 seconds of silence, so the incoming packet finds no row to translate"
    correct: true
    why: "UDP rows only live as long as traffic keeps them fresh; that's why such apps send keepalives."
  - text: "UDP rows never exist"
    why: "conntrack tracks UDP too, with short timers because UDP has no close."
  - text: "The phone's address changed"
    why: "The address stayed; the NAT router just forgot the conversation."
```

## NAT on top of the table

With the table in place, NAT is small. On a conversation's first packet, a `nat` chain chooses the
new address (and port, if needed) and conntrack records it in the reply tuple. Everything else
follows from the row.

| You write | Hook | What the row records |
|---|---|---|
| `snat to 203.0.113.2` | postrouting | replies will arrive for `203.0.113.2`; rewrite their destination back |
| `masquerade` | postrouting | the same, using whatever address the outgoing interface has |
| `dnat to 192.168.1.20` | prerouting | replies will come from `192.168.1.20`; rewrite their source to the public address |

Follow one connection through `snat to 203.0.113.2` on edge and both directions are visible.
Only the inside address changes; the ports here stay as pc1 chose them (port preservation,
below). On the way back, conntrack finds the row from the reply tuple and undoes the rewrite, with
no `nat` rule consulted again:

```figure
type: stack
title: One TCP connection through source NAT on edge, both directions
layers:
  - {name: IPv4, bytes: 20, about: "source and destination address"}
  - {name: TCP, bytes: 20, about: "source and destination port"}
hops:
  - {at: "pc1 → edge", values: {IPv4: "192.168.1.10 → 198.51.100.10", TCP: "40000 → 8000"}}
  - {at: "edge → web", values: {IPv4: "203.0.113.2 → 198.51.100.10", TCP: "40000 → 8000"}}
  - {at: "web → edge", values: {IPv4: "198.51.100.10 → 203.0.113.2", TCP: "8000 → 40000"}}
  - {at: "edge → pc1", values: {IPv4: "198.51.100.10 → 192.168.1.10", TCP: "8000 → 40000"}}
```

The conntrack row for it holds two tuples: the original direction as pc1 sent it
(`192.168.1.10:40000 → 198.51.100.10:8000`) and the reply direction as web will send it
(`198.51.100.10:8000 → 203.0.113.2:40000`). The difference between the two is the translation.

**Port Address Translation** (PAT) falls out of the reply tuple too. Two inside hosts using the
same source port to the same server would produce identical reply tuples. Conntrack refuses to
make two rows with the same reply tuple, so the second connection gets another source port. Linux
keeps the inside port when it can ("port preservation") and picks a free one when it can't.

<details class="deeper"><summary>Going deeper: how Linux picks the new port</summary>

When port preservation fails, Linux searches for a free port in the same class as the original:
1–511, 600–1023, or 1024–65535. It starts from a pseudo-random point in that range and walks
forward until the resulting reply tuple is unused. You can narrow the search with a range
(`masquerade to :20000-29999`), or make it fully random with the `random` flag, which hides the
inside hosts' port choices from the outside.

Since the reply tuple includes the remote address and port, the same public port can be reused for
conversations to *different* servers. A Linux NAT therefore runs out of ports only toward one busy
destination, not overall: about 64,000 concurrent connections from one public address to one
server's port 443.

</details>

```show
title: Port preservation, and when it can't
text: Two inside hosts both use source port 40000 to the same web server through edge's masquerade.
simplifies: Only the SYNs and rows are shown; replies are rewritten from the rows as before.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: 192.168.1.10}
    pc2: {at: [40, 220], kind: host, label: 192.168.1.11}
    edge: {at: [260, 130], label: edge}
    web: {at: [480, 130], kind: host, label: 198.51.100.10}
  links: [pc1-edge, pc2-edge, edge-web]
tables:
  "edge: reply tuples":
    columns: [inside, reply expected at]
    rows: []
simulate:
  - caption: pc1's connection keeps its port. Its reply tuple expects answers at 203.0.113.2:40000.
    send:
      - {from: pc1, to: edge, label: "src .10:40000", color: "#e8590c"}
      - {from: edge, to: web, label: "src 203.0.113.2:40000", color: "#e8590c", at: 0.8, pdu: {proto: TCP SYN, Source: "203.0.113.2:40000", Destination: "198.51.100.10:8000"}}
    tables: {"edge: reply tuples": {set: [["192.168.1.10:40000", "203.0.113.2:40000"]]}}
  - caption: pc2 uses port 40000 too. Keeping it would give the same reply tuple as pc1's row, which conntrack refuses, so pc2's connection gets a free port instead.
    send:
      - {from: pc2, to: edge, label: "src .11:40000", color: "#e8590c"}
      - {from: edge, to: web, label: "src 203.0.113.2:40001", color: "#e8590c", at: 0.8, pdu: {proto: TCP SYN, Source: "203.0.113.2:40001", Destination: "198.51.100.10:8000"}, new: [Source]}
    tables: {"edge: reply tuples": {set: [["192.168.1.11:40000", "203.0.113.2:40001"]]}}
```

```quiz
question: "Which NAT action belongs in prerouting?"
choices:
  - text: "dnat, because it changes the destination the routing decision is about to read"
    correct: true
    why: "Rewriting the destination after routing would leave the packet already headed the wrong way."
  - text: "masquerade"
    why: "Masquerade uses the egress interface's address, known only at postrouting."
  - text: "snat"
    why: "Source NAT runs at postrouting too, for the same reason."
```

When an address or port changes, the kernel also recalculates the IPv4 header checksum and the TCP
or UDP checksum, which covers both addresses through its "pseudo-header". You never see it, but it's
why NAT costs some processor time on every packet.

## What goes wrong

**The table fills.** It has a size limit, `nf_conntrack_max`, set from the machine's memory. A flood
of new connections, or millions of idle UDP rows, can reach it. New conversations are then dropped,
and the kernel logs `nf_conntrack: table full, dropping packet`. Existing ones carry on, so the
symptom is "some things work, new things don't".

**A timer expires under a live conversation.** An SSH session idle behind a firewall with a short TCP
timer loses its row. The next keystroke arrives at the outside as a packet nobody expects, and is
dropped or reset. Keepalives, or longer timers, fix it.

**The two directions take different paths.** Conntrack only sees packets that pass through *this*
router. If the request leaves by one firewall and the reply returns by another, each sees half a
conversation. The reply alone looks `new` to the second firewall, and a stateful rule drops it.
This **asymmetric routing** is common with two firewalls and equal-cost routes, and it's why
firewall pairs share their tables, or why traffic is steered so each conversation stays on one.

<details class="deeper"><summary>Going deeper: table-full drops, and sharing a table between two firewalls</summary>

When the table is full, the kernel first tries to evict an *unassured* row, one not yet marked
`[ASSURED]`. It looks in the new row's hash bucket and the next few (eight buckets in all). Only if
it finds none does it drop the new packet. So a SYN flood fills the table with unassured rows that
get evicted, while real, assured conversations survive. Watch `conntrack -S` for the `drop` and
`early_drop` counters. Compare `/proc/sys/net/netfilter/nf_conntrack_count` against
`nf_conntrack_max`.

Firewall pairs share their tables with **conntrackd**, which sends row updates to the peer over a
dedicated link. Then the peer already has the row when the reply (or a failover) arrives.
Synchronisation is asynchronous, so a reply that overtakes its own update can still be dropped;
designs that avoid asymmetry by routing are more robust.

</details>

```show
title: Asymmetric routing through two firewalls
text: fw1 and fw2 both run "accept established, related; drop the rest". The request leaves by fw1; the reply comes back by fw2.
simplifies: The routers that split the paths aren't drawn; one request and one reply.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: inside}
    fw1: {at: [260, 40], label: fw1}
    fw2: {at: [260, 220], label: fw2}
    web: {at: [480, 130], kind: host, label: web}
  links: [pc1-fw1, pc1-fw2, fw1-web, fw2-web]
tables:
  "conntrack rows":
    columns: [firewall, row for pc1 → web]
    rows: [[fw1, none], [fw2, none]]
simulate:
  - caption: pc1's SYN leaves by fw1, which makes a row for the conversation.
    send: [{path: [pc1, fw1, web], label: SYN, color: "#1c7ed6", pdu: {proto: TCP SYN, Flags: SYN}}]
    tables: {"conntrack rows": {set: [[fw1, SYN_SENT]]}}
  - caption: web's SYN-ACK comes back by fw2. fw2 never saw the SYN, so for it this packet is new, and its stateful rule drops it.
    send: [{path: [web, fw2, pc1], label: SYN-ACK, color: "#c92a2a", drop: "new at fw2", pdu: {proto: TCP SYN-ACK, Flags: "SYN, ACK"}}]
    tables: {"conntrack rows": {set: [[fw2, "none: reply looks new"]]}}
```

**A rule change doesn't take.** Because NAT reads its rules only for a first packet, a fix to a NAT
rule seems to do nothing for a conversation that's already open. Deleting its row (or waiting) makes
the next packet start afresh.

**The order is wrong.** In a `nat` chain, as in any chain, the first matching rule decides. A broad
"everything in `192.168.0.0/16`" rule above a specific one for a single server **shadows** it.

```quiz
question: "Some new connections through a Linux firewall fail while existing ones carry on, and the kernel logs 'table full, dropping packet'. What happened?"
choices:
  - text: "The conntrack table reached nf_conntrack_max, so new conversations can't get a row"
    correct: true
    why: "Existing rows keep working; only new ones are dropped, which gives the 'old works, new doesn't' symptom."
  - text: "The NAT rules were deleted"
    why: "Then existing translated conversations would also be affected over time, and the log message would differ."
  - text: "A routing loop"
    why: "A loop would break existing traffic too, and says nothing about a full table."
```

## Seen in a running lab

In `services-nat`, once edge translates the office's source addresses to its public `203.0.113.2`
(the lab's first task, an SNAT rule), the conntrack row for a connection from pc1 to
web shows both tuples, with the translated address in the reply tuple:

```text
pc1# curl -s -m 3 http://198.51.100.10:8000/
you are 203.0.113.2 port 34208
edge# conntrack -L -p tcp
tcp      6 119 TIME_WAIT src=192.168.1.10 dst=198.51.100.10 sport=34208 dport=8000 src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=34208 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 1 flow entries have been shown.
```

The web server reports the address it saw, `203.0.113.2`: the translation worked. The row reads left
to right: protocol `tcp` (number 6), 119 seconds left on its timer, and the TCP state `TIME_WAIT`,
because curl's short connection had already closed (the 120-second `TIME_WAIT` timer from the table
above, one second in). Then come the two tuples. The original tuple is the packet as pc1 sent it,
from `192.168.1.10`. The reply tuple is what edge expects back: from the web server to `203.0.113.2`,
edge's public address, on the same port 34208. That difference between the tuples is the NAT. edge kept
the source port, since nothing else was using it. `[ASSURED]` shows traffic was seen in both
directions.

## Check your understanding

1. You add a DNAT rule in a chain hooked to postrouting. Will it work? Why or why not?

   <details class="deeper"><summary>Answer</summary>

   No. By postrouting the routing decision has been made using the old destination, so the packet
   is already headed the wrong way. Linux won't even accept it: `nft` answers `Could not process
   rule: Operation not supported`. DNAT belongs in prerouting (or output, for the router's own packets).

   </details>

2. A conntrack row reads `src=10.1.1.5 dst=192.0.2.9 sport=5000 dport=53` then
   `src=192.0.2.9 dst=203.0.113.7 sport=53 dport=5000`. What does the router do with a UDP packet
   from `192.0.2.9:53` to `203.0.113.7:5000`?

   <details class="deeper"><summary>Answer</summary>

   It matches the reply tuple, so it's an answer to `10.1.1.5`'s Domain Name System (DNS) question.
   The router rewrites the destination to `10.1.1.5:5000` and forwards it. The packet is
   `established`.

   </details>

3. A firewall accepts `established,related` and drops everything else from outside. A web server
   outside sends a crafted packet with only ACK set to an inside host. What state is it, and what
   happens?

   <details class="deeper"><summary>Answer</summary>

   `new`: with the default `nf_conntrack_tcp_loose = 1`, a lone ACK starts a row. It isn't
   `established`, so the firewall drops it. A rule that dropped only `invalid` would have let it in.

   </details>

4. You fix a wrong SNAT rule, but a long download that started before the fix still leaves with the
   old address. Why, and what are your two options?

   <details class="deeper"><summary>Answer</summary>

   NAT rules run only for a connection's first packet; the download is translated from its existing
   row. Delete the row (`conntrack -D` with a filter) so the next packet starts a new one, or let the
   download finish.

   </details>

5. Why does a UDP-based phone behind NAT stop receiving calls after a quiet minute, while an idle
   SSH session survives the night?

   <details class="deeper"><summary>Answer</summary>

   UDP rows last 30 seconds one way, 120 seconds once both directions were seen, so a quiet phone
   loses its row and incoming packets find nothing. An established TCP row lasts five days by
   default.

   </details>

## Where you'll see this

- `services-nat`: source NAT, PAT and port preservation, static NAT, a port forward, and reading
  conntrack rows.
- `services-acls`: a stateless list against a stateful nftables filter, and the crafted ACK.
- `services-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.
- `tshoot-asymmetry-ecmp`: two firewalls, two paths.

## Reference

- [Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): the five hooks and their priorities
- [nftables wiki: Configuring chains](https://wiki.nftables.org/wiki-nftables/index.php/Configuring_chains): chain types, hooks and priority names
- [nftables wiki: Performing Network Address Translation](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `snat`, `dnat`, `masquerade`
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): timers, `nf_conntrack_max`, `nf_conntrack_tcp_loose`
- [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): listing, events and deleting rows
- [RFC 3022](https://www.rfc-editor.org/rfc/rfc3022) and [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787): NAT, NAPT and port preservation
- [Linux 4.7 commit 3bb398d925ec, "netfilter: nf_ct_helper: disable automatic helper assignment"](https://github.com/torvalds/linux/commit/3bb398d925ec73e42b778cf823c8f4aecae359ea): why helpers stopped being automatic (explicit rules are the secure way to assign them)
- [Linux nf_conntrack_core.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_conntrack_core.c): default table size from RAM, early drop over eight buckets
- [Linux nf_conntrack_proto_udp.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_conntrack_proto_udp.c): the two-second rule before the UDP stream timer
- [Linux nf_nat_core.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_nat_core.c): port classes and the random starting point of the port search
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): hook priority names, sets, `masquerade to` ranges
- [Kernel Newbies, Linux 3.13](https://kernelnewbies.org/Linux_3.13): nftables merged (January 2014)
- [conntrack-tools user manual](https://conntrack-tools.netfilter.org/manual.html): `conntrackd` state sync over a dedicated link
