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

### Tables, chains and priorities

You don't write rules into a hook directly. With **nftables**, the tool these labs use:

- A **table** is a named container for your rules, in a **family**: `ip` (IPv4), `ip6` or `inet`
  (both).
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

## The conntrack table

### A conversation, written twice

Conntrack names each conversation by its **5-tuple**: source and destination address, protocol, and
source and destination port. Internet Control Message Protocol (ICMP) messages have no ports, so
their type and an identifier stand in. Every row
stores two tuples:

- the **original** tuple, as the first packet looked when it arrived;
- the **reply** tuple, what the answers are expected to look like.

With no NAT, the reply tuple is just the original turned round. When NAT is involved, the reply
tuple is where the translation lives:

```text
original: src=192.168.1.10 dst=198.51.100.10 sport=40000 dport=8000
reply:    src=198.51.100.10 dst=203.0.113.2  sport=8000  dport=40000
```

An answer arriving for `203.0.113.2:40000` matches the reply tuple, so the router knows it belongs
to this conversation and rewrites its destination back to `192.168.1.10`. A row also holds a
**timer** (seconds until it's forgotten if nothing else is seen), flags such as `[ASSURED]` (seen
both ways) or `[UNREPLIED]` (nothing back yet), and, for Transmission Control Protocol (TCP), the connection's state.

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

### Each packet gets a state

Filters can ask conntrack how a packet relates to the table, with `ct state`:

| State | Meaning | Example |
|---|---|---|
| `new` | the packet started a row: the table had no conversation for it | a laptop's first synchronise (SYN) packet to a web server |
| `established` | it belongs to a row that has seen traffic both ways | the server's answer, with SYN and acknowledgement (ACK) set, and everything after |
| `related` | a new flow tied to an existing row | an ICMP "port unreachable" about a UDP packet you sent |
| `invalid` | conntrack can't make sense of it | a TCP segment far outside the connection's window |

A **stateful filter** is then one short rule: accept `established` and `related`, drop the rest. It
lets every answer in, for TCP and the flag-less User Datagram Protocol (UDP) alike, and nothing that starts from outside.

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
conversation that goes quiet for half a minute loses its row, and why voice and chat apps behind
NAT send small **keepalives**.

## NAT on top of the table

With the table in place, NAT is small. On a conversation's first packet, a `nat` chain chooses the
new address (and port, if needed) and conntrack records it in the reply tuple. Everything else
follows from the row.

| You write | Hook | What the row records |
|---|---|---|
| `snat to 203.0.113.2` | postrouting | replies will arrive for `203.0.113.2`; rewrite their destination back |
| `masquerade` | postrouting | the same, using whatever address the outgoing interface has |
| `dnat to 192.168.1.20` | prerouting | replies will come from `192.168.1.20`; rewrite their source to the public address |

**Port Address Translation** (PAT) falls out of the reply tuple too. Two inside hosts using the
same source port to the same server would produce identical reply tuples. Conntrack refuses to
make two rows with the same reply tuple, so the second connection gets another source port. Linux
keeps the inside port when it can ("port preservation") and picks a free one when it can't.

When an address or port changes, the kernel also recalculates the IPv4 header checksum and the TCP
or UDP checksum, which covers both addresses through its "pseudo-header". You never see it, but it's
why NAT costs some processor time on every packet.

## What goes wrong

**The table fills.** It has a size limit, `nf_conntrack_max`, set from the machine's memory. A flood
of new connections, or millions of idle UDP rows, can reach it. New conversations are then dropped,
and the kernel logs `nf_conntrack: table full, dropping packet`. Existing ones carry on, so the
symptom is "some things work, new things don't".

**A timer expires under a live conversation.** An SSH session idle behind a firewall with a short TCP
timer loses its row; the next keystroke arrives at the outside as a packet nobody expects and is
dropped or reset. Keepalives, or longer timers, fix it.

**The two directions take different paths.** Conntrack only sees packets that pass through *this*
router. If the request leaves by one firewall and the reply returns by another, each sees half a
conversation. The reply alone looks `new` to the second firewall, and a stateful rule drops it.
This **asymmetric routing** is common with two firewalls and equal-cost routes, and it's why
firewall pairs share their tables, or why traffic is steered so each conversation stays on one.

**A rule change doesn't take.** Because NAT reads its rules only for a first packet, a fix to a NAT
rule seems to do nothing for a conversation that's already open. Deleting its row (or waiting) makes
the next packet start afresh.

**The order is wrong.** In a `nat` chain, as in any chain, the first matching rule decides. A broad
"everything in `192.168.0.0/16`" rule above a specific one for a single server **shadows** it.

## Check your understanding

1. You add a DNAT rule in a chain hooked to postrouting. Will it work? Why or why not?

   <details class="deeper"><summary>Answer</summary>

   No. By postrouting the routing decision has been made using the old destination, so the packet
   is already headed the wrong way. Linux won't even accept it: `nft` answers `Could not process
   rule: Not supported`. DNAT belongs in prerouting (or output, for the router's own packets).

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
- `services-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
- `tshoot-asymmetry-ecmp`: two firewalls, two paths.

## Reference

- [Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): the five hooks and their priorities
- [nftables wiki: Configuring chains](https://wiki.nftables.org/wiki-nftables/index.php/Configuring_chains): chain types, hooks and priority names
- [nftables wiki: Performing Network Address Translation](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `snat`, `dnat`, `masquerade`
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): timers, `nf_conntrack_max`, `nf_conntrack_tcp_loose`
- [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): listing, events and deleting rows
- [RFC 3022](https://www.rfc-editor.org/rfc/rfc3022) and [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787): NAT, NAPT and port preservation
- [Secure use of iptables and connection tracking helpers](https://home.regit.org/netfilter-en/secure-use-of-helpers/): why helpers stopped being automatic
