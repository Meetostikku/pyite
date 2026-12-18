# The BGP finite-state machine and session establishment

## Before you start

- `routing-static`: Internet Protocol (IP) forwarding, longest-prefix match, and reading packet captures.

## Scenario

Two independent networks — **Autonomous System (AS) 65001** (`r1`) and **AS 65002** (`r2`) — run Nokia SR Linux and connect over a point-to-point `/31` peering link (`r1–r2`). Every interface is up, so `r1` can ping `r2` across `10.0.12.0/31`, but no Border Gateway Protocol (BGP) is configured yet. Your job is to bring up an External Border Gateway Protocol (eBGP) session and watch how two peers negotiate parameters on the wire.

| Node | Platform | Role / AS | Loopback | Peering interface |
|---|---|---|---|---|
| `r1` | SR Linux | Border router, AS 65001 | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.12.0/31` → `r2` |
| `r2` | SR Linux | Border router, AS 65002 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.12.1/31` → `r1` |

## Concepts for this lab

**The problem.** Inside one organization, an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS) floods a full map of every link to every router. Between two separate organizations that won't work. Each organization is an **Autonomous System (AS)**, identified by an **Autonomous System Number (ASN)** such as `65001`. Operators won't share their internal maps with another AS. They still need two things at the border: control over which routes go in and out, and a way to stop routing loops.

**The answer: a path vector.** BGP version 4 (Request for Comments (RFC) 4271) is a **path-vector** protocol. Every route carries the ordered list of ASNs it has crossed, the `AS_PATH`. If a router sees its own ASN in that list, the route has come back to where it started, so the router rejects it. Think of international mail: each country stamps a mailbag at its border, so a bag that returns with your own stamp has gone in a circle. The analogy stops at the data plane: BGP stamps *route advertisements*, not user packets.

**Sessions are configured, not discovered.** OSPF and IS-IS find their neighbors by themselves, with multicast. BGP doesn't. You configure each peer's IP address and ASN by hand. The two routers then open a **Transmission Control Protocol (TCP)** connection to port **179** (RFC 4271 §1). TCP takes care of delivery, ordering and retransmission, so BGP stays quiet once both sides are in sync. By convention, eBGP sends its packets with an IP Time to Live (TTL) of `1` (noted in RFC 5082 §1). So an eBGP session only forms across a directly connected link, unless you configure multihop.

**Every message starts the same way.** Each BGP message begins with the same **19-byte common header** (RFC 4271 §4.1): a 16-byte `Marker` (all `0xff`), a 2-byte total `Length` and a 1-byte `Type`. The type says which of the four messages follows:

| Type | Message | What it's for |
|---|---|---|
| `1` | `OPEN` | the first message on a new session: who I am, and what I support |
| `2` | `UPDATE` | routes to add or withdraw |
| `3` | `NOTIFICATION` | an error; the sender then closes the session |
| `4` | `KEEPALIVE` | "I'm still here" |

```figure
type: header
title: BGP common header, the start of every BGP message
note: "Layout from RFC 4271 §4.1."
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "Sixteen bytes of 1s, a framing marker kept from old authentication"}
  - {name: Length, bits: 16, about: "Total message length in bytes, header included"}
  - {name: Type, bits: 8, about: "Message type: 1 OPEN, 2 UPDATE, 3 NOTIFICATION, 4 KEEPALIVE", highlight: true}
```

**The `OPEN` message.** Right after TCP connects, each peer introduces itself with an **`OPEN`** message (RFC 4271 §4.2). It has five fields:

```figure
type: header
title: BGP OPEN message body, sent by r1
note: "Layout from RFC 4271 §4.2."
fields:
  - {name: Version, bits: 8, value: 4, about: "BGP protocol version, always 4"}
  - {name: My Autonomous System, short: My AS, bits: 16, value: 65001, about: "The sender's AS number (23456 if it needs 4 bytes)", highlight: true}
  - {name: Hold Time, bits: 16, value: 90, about: "Seconds the sender proposes to wait between messages"}
  - {name: BGP Identifier, bits: 32, value: "10.255.0.1", about: "The sender's router ID", highlight: true}
  - {name: Optional Parameters Length, short: Opt Parm Len, bits: 8, about: "Length in bytes of the optional parameters"}
  - {name: Optional Parameters, bits: var, about: "Capabilities the sender supports, as type-length-value entries"}
```

- **Version (`4`):** BGP-4.
- **My AS (16 bits):** the sender's ASN. A sender whose ASN needs 4 bytes (above `65535`) puts `23456` (`AS_TRANS`) here.
- **Hold Time (16 bits):** the longest the sender proposes to wait between messages, in seconds (`90` s by default on SR Linux).
- **BGP Identifier (32 bits):** the sender's unique router ID (`10.255.0.1` on `r1`, `10.255.0.2` on `r2`).
- **Optional Parameters:** the **Capabilities** the sender supports (RFC 5492), each coded as a Type-Length-Value (TLV) entry. Examples: `MP_BGP` (Code `1`, Multiprotocol Extensions), `ROUTE_REFRESH` (Code `2`), `GRACEFUL_RESTART` (Code `64`) and `4-OCTET_ASN` (Code `65`, RFC 6793).

**What each router checks.** On `r1–r2`, `r1` sends `Version = 4`, `My AS = 65001`, `Hold Time = 90`, `BGP Identifier = 10.255.0.1` and its capability list. `r2` answers with `My AS = 65002`, `Hold Time = 90` and `BGP Identifier = 10.255.0.2`. Each router then asks three questions about the `OPEN` it received:

1. Does `My AS` match the `peer-as` I configured for this neighbor?
2. Is the remote `BGP Identifier` non-zero, and different from my own?
3. Which capabilities do we both advertise? Only those get used.

A capability that only one side supports is simply not used. If a router *requires* it, it refuses the session with `NOTIFICATION` Code `2`, Subcode `7` (RFC 5492 §5).

**When something is wrong.** A router that finds a fatal error sends a `NOTIFICATION` message. It carries an Error Code, an Error Subcode and the offending bytes. The router then closes TCP at once and drops back to `Idle`. A mismatched ASN, for example, is Code `2`, Subcode `2` (Bad Peer AS). An operator shutdown is Code `6`, Subcode `2` (Administrative Shutdown, RFC 4486).

Here is what a fatal error looks like on the wire. Suppose `r2` had been told to expect AS 65009 on this session:

```show
title: A wrong peer AS ends the session with a NOTIFICATION
text: Simulated. A what-if, not this lab's configuration. r2 expects AS 65009 but r1 is AS 65001.
start:
  ports: {r1:e1-1: {text: OpenSent, tone: info}, r2:e1-1: {text: OpenSent, tone: info}}
simulate:
  - caption: TCP is up and r1 sends its OPEN with My AS 65001, Hold Time 90 and BGP Identifier 10.255.0.1.
    send: [{from: r1, to: r2, label: "OPEN AS65001", color: "#1c7ed6"}]
  - caption: r2 compares My AS with its configured peer-as, 65009. They differ, so r2 answers with NOTIFICATION code 2, subcode 2, Bad Peer AS.
    send: [{from: r2, to: r1, label: "NOTIFICATION 2/2 Bad Peer AS", color: "#c92a2a"}]
  - caption: Both sides close TCP at once and drop back to Idle. No routes were exchanged. r1 will try again after its retry timer.
    ports: {r1:e1-1: {text: Idle, tone: bad}, r2:e1-1: {text: Idle, tone: bad}}
```

**The state machine.** Before any routes move, both peers walk through BGP's six-state **Finite State Machine (FSM)** (RFC 4271 §8). The next section steps through it. Two routers can also both dial at the same moment; BGP has a tie-break rule for that, and you'll predict it below.

**Where you'll see it.** In `show network-instance default protocols bgp neighbor`, a healthy session reads `established`, with a climbing `Uptime` and the `[Rx/Active/Tx]` prefix counters. A misconfigured or unreachable peer stays stuck in `active` or `connect`, with zero uptime. For the full wire formats and the `NOTIFICATION` code table, see `bgp-reading-sessions-and-ribs`.

## How a BGP session comes up

These are the six states of the BGP FSM (RFC 4271 §8). `r1` and `r2` walk through them before any routes move over TCP port `179`:

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Connect: start
  Connect --> Active: TCP fails
  Active --> Connect: retry timer
  Connect --> OpenSent: TCP up / send OPEN
  Active --> OpenSent: TCP up / send OPEN
  OpenSent --> OpenConfirm: valid OPEN / send KEEPALIVE
  OpenConfirm --> Established: rx KEEPALIVE
```

When `r1` (`10.0.12.0`) tries to peer with `r2` (`10.0.12.1`), each state tells you where the handshake stands:

- **Idle:** BGP is down or waiting for a start event and refuses incoming connections.
- **Connect:** `r1` sends a TCP Synchronize (SYN) to `10.0.12.1:179` and waits for the handshake to finish.
- **Active:** TCP failed (for example, `r2` isn't listening yet). `r1` listens while it waits for the `ConnectRetry` timer (default 120 seconds, RFC 4271 §10), then tries again. A peer stuck in `Active` almost always means missing config, a firewall, or broken reachability.
- **OpenSent:** TCP is up. `r1` sent an `OPEN` carrying AS `65001`, its proposed Hold Time, router-id `10.255.0.1` and its capabilities. Now it waits for `r2`'s `OPEN`.
- **OpenConfirm:** `r1` checked `r2`'s `OPEN` (it matches `peer-as 65002`, has a valid Hold Time and a different router-id) and sent a `KEEPALIVE`. Now it waits for `r2`'s `KEEPALIVE`, or a `NOTIFICATION` error.
- **Established:** both sides have confirmed. `UPDATE` messages can now flow.

Step through those states on the `r1–r2` link once both routers are configured; the chip at each end is that router's state:

```show
title: eBGP session establishment (TCP, OPEN, KEEPALIVE)
text: Simulate traces the FSM handshake between AS65001 (r1) and AS65002 (r2).
start:
  ports:
    r1:e1-1: {text: Connect, tone: muted}
    r2:e1-1: {text: Active, tone: muted}
simulate:
  - caption: r1 opens a TCP connection with destination address 10.0.12.1 and destination port 179. r2 is listening, so it answers with SYN-ACK and the TCP handshake completes.
    send:
      - {from: r1, to: r2, label: "TCP SYN :179", speed: 500, color: "#1c7ed6", pdu: {proto: TCP SYN, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Dst port: "179"}}
      - {from: r2, to: r1, label: "TCP SYN-ACK", speed: 500, color: "#1c7ed6", at: 0.6, pdu: {proto: TCP SYN-ACK, Source IP: 10.0.12.1, Destination IP: 10.0.12.0, Source port: "179"}}
  - caption: With TCP up, each side sends an OPEN with its AS number, proposed Hold Time and router-id, and moves to OpenSent to wait for the other's.
    send:
      - {from: r1, to: r2, label: "OPEN AS65001 (id .1)", color: "#1c7ed6", pdu: {proto: BGP OPEN, My AS: "65001", Hold time: 90 s, BGP ID: 10.255.0.1}}
      - {from: r2, to: r1, label: "OPEN AS65002 (id .2)", color: "#1c7ed6", at: 0.4, pdu: {proto: BGP OPEN, My AS: "65002", Hold time: 90 s, BGP ID: 10.255.0.2}}
    ports:
      r1:e1-1: {text: OpenSent, tone: warn}
      r2:e1-1: {text: OpenSent, tone: warn}
  - caption: Each OPEN matches what the other expects (the peer AS, a valid Hold Time, a different router-id), so each answers with a KEEPALIVE and moves to OpenConfirm.
    send:
      - {from: r1, to: r2, label: "KEEPALIVE", color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
      - {from: r2, to: r1, label: "KEEPALIVE", color: "#2b8a3e", at: 0.2, pdu: {proto: BGP KEEPALIVE, Length: 19 bytes}}
    ports:
      r1:e1-1: {text: OpenConfirm, tone: warn}
      r2:e1-1: {text: OpenConfirm, tone: warn}
  - caption: Receiving the other's KEEPALIVE moves both to Established. Now UPDATEs can flow; here each has nothing to advertise yet, so each sends an End-of-RIB marker, an empty UPDATE meaning "that's all I have".
    send:
      - {from: r1, to: r2, label: "UPDATE (End-of-RIB)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Withdrawn: none, NLRI: none (End-of-RIB)}}
      - {from: r2, to: r1, label: "UPDATE (End-of-RIB)", color: "#2b8a3e", at: 0.3, pdu: {proto: BGP UPDATE, Withdrawn: none, NLRI: none (End-of-RIB)}}
    ports:
      r1:e1-1: {text: Established, tone: ok}
      r2:e1-1: {text: Established, tone: ok}
```

**Predict:** After you configure BGP on `r1` alone (before touching `r2`), which FSM state will `r1` sit in? Once both routers are configured, they may both open TCP at once and end up with two connections for one session. Which router's connection do you think survives, and what could the tie-break be based on?

**Task 1.** On `r1`, configure BGP in the `default` network-instance for AS 65001 with router-id `10.255.0.1`. Enable Internet Protocol version 4 (IPv4) unicast (`ipv4-unicast`), create peer-group `ebgp` with `peer-as 65002`, and add neighbor `10.0.12.1` to it:

```on:r1
enter candidate
set / network-instance default protocols bgp autonomous-system 65001
set / network-instance default protocols bgp router-id 10.255.0.1
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group ebgp peer-as 65002
set / network-instance default protocols bgp neighbor 10.0.12.1 peer-group ebgp
commit now
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     bgp router-id 10.255.0.1
     neighbor 10.0.12.1 remote-as 65002
     address-family ipv4 unicast
      neighbor 10.0.12.1 activate
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-basic-net-0.html
junos:
  cmd: |
    set routing-options autonomous-system 65001
    set routing-options router-id 10.255.0.1
    set protocols bgp group ebgp type external
    set protocols bgp group ebgp peer-as 65002
    set protocols bgp group ebgp neighbor 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: |
    /configure router "Base" autonomous-system 65001
    /configure router "Base" router-id 10.255.0.1
    /configure router "Base" bgp group "ebgp" peer-as 65002
    /configure router "Base" bgp neighbor "10.0.12.1" group "ebgp"
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```

**Task 2.** Configure the mirror image on `r2` (AS 65002, router-id `10.255.0.2`, `peer-as 65001`, neighbor `10.0.12.0`):

```on:r2
enter candidate
set / network-instance default protocols bgp autonomous-system 65002
set / network-instance default protocols bgp router-id 10.255.0.2
set / network-instance default protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance default protocols bgp group ebgp peer-as 65001
set / network-instance default protocols bgp neighbor 10.0.12.0 peer-group ebgp
commit now
```

Verify the session state, transport ports, and capabilities on `r1`:

```on:r1
show network-instance default protocols bgp neighbor
info from state network-instance default protocols bgp neighbor 10.0.12.1 transport
info from state network-instance default protocols bgp neighbor 10.0.12.1 advertised-capabilities
```

```vendors
ios-xe:
  cmd: |
    show ip bgp summary
    show ip bgp ipv4 unicast neighbors 10.0.12.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show bgp summary
    show bgp neighbor 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: |
    show router bgp summary all
    show router bgp neighbor 10.0.12.1
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```

You should see `10.0.12.1` in `established` with `[0/0/0]` under `[Rx/Active/Tx]` and capabilities `[ ROUTE_REFRESH, 4-OCTET_ASN, MP_BGP, GRACEFUL_RESTART ]`:

```text
+-----------+-----------+-------+-------+---------+-------------+--------------+--------------+----------------+
| Net-Inst  | Peer      | Group | Flags | Peer-AS | State       | Uptime       | AFI/SAFI     | [Rx/Active/Tx] |
+===========+===========+=======+=======+=========+=============+==============+==============+================+
| default   | 10.0.12.1 | ebgp  | S     | 65002   | established | 0d:0h:0m:35s | ipv4-unicast | [0/0/0]        |
+-----------+-----------+-------+-------+---------+-------------+--------------+--------------+----------------+
```

Each column of that table:

| Column | Here | What it tells you |
|---|---|---|
| `Net-Inst` | `default` | the routing instance |
| `Peer`, `Peer-AS` | `10.0.12.1`, `65002` | the remote neighbor and its AS |
| `Group` | `ebgp` | the peer-group template |
| `Flags` | `S` | a statically configured neighbor |
| `State`, `Uptime` | `established`, `0d:0h:0m:35s` | the FSM state, and how long it has stayed `established` |
| `AFI/SAFI` | `ipv4-unicast` | the negotiated address family (Address Family Identifier / Subsequent Address Family Identifier) |
| `[Rx/Active/Tx]` | `[0/0/0]` | routes received into `Adj-RIB-In`, active in `Loc-RIB`, and transmitted from `Adj-RIB-Out` |

`Adj-RIB-In`, `Loc-RIB` and `Adj-RIB-Out` are each a Routing Information Base (RIB): a table of routes. `bgp-ebgp-fundamentals-export-rib` explains them. Here all three counts are `0`.

Open **Capture** on `r1–r2` and pick the **BGP** preset. Then run `tools network-instance default protocols bgp neighbor 10.0.12.1 reset-peer` on `r1`. The reset makes both routers send a fresh `OPEN`, so you can inspect its fields: **My AS**, **Hold Time**, **BGP Identifier** and **Capabilities**.

### What happened

While only `r1` was configured, `r2` refused port 179 with a TCP Reset (`RST`). That left `r1` cycling in `active`. Once `r2` came up, both routers exchanged `OPEN` and `KEEPALIVE` messages and reached `established`.

**Who wins a collision.** If both routers open TCP to port `179` at once, there are two connections for one session: a **connection collision**. RFC 4271 §6.8 resolves it: the router with the **higher** 32-bit BGP Identifier keeps the connection *it* opened. The other connection is closed with `NOTIFICATION` Cease / Connection Collision Resolution (Code `6`, Subcode `7`, RFC 4486).

Step through both halves of what you just did: `r1` alone, then the collision once `r2` was configured too.

```show
title: From Active to Established, and who wins a collision
text: Simulated, in the order this lab produced it.
start:
  ports: {r1:e1-1: {text: Idle, tone: muted}, r2:e1-1: {text: no BGP, tone: muted}}
simulate:
  - caption: After Task 1 only r1 runs BGP. It opens TCP with destination 10.0.12.1 port 179, but nothing on r2 listens there, so r2's kernel answers with a TCP RST.
    send:
      - {from: r1, to: r2, label: "SYN :179", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "RST", color: "#c92a2a", at: 0.7}
    ports: {r1:e1-1: {text: Active, tone: warn}}
  - caption: r1 sits in Active, listening and waiting for its retry timer. A peer stuck in Active almost always means missing configuration, a filter, or no route.
  - caption: After Task 2, both routers dial within a few milliseconds, so two connections exist, one opened by each side. In our captures r2's came first and carried r2's OPEN; r2 then sent its OPEN on r1's connection too.
    send:
      - {from: r2, to: r1, label: "SYN + OPEN (r2's conn)", color: "#1c7ed6"}
      - {from: r1, to: r2, label: "SYN (r1's conn)", color: "#1c7ed6", at: 0.3}
      - {from: r2, to: r1, label: "OPEN on r1's conn", color: "#1c7ed6", at: 0.6}
    ports: {r1:e1-1: {text: OpenConfirm, tone: info}, r2:e1-1: {text: OpenConfirm, tone: info}}
  - caption: Collision. The higher BGP Identifier keeps the connection it opened. 10.255.0.2 beats 10.255.0.1, so r1 gives up the connection it opened. RFC 4271 says to send NOTIFICATION Cease (6/7); in our captures SR Linux closed it with a plain TCP FIN and no NOTIFICATION.
    send: [{from: r1, to: r2, label: "FIN on r1's conn", color: "#868e96"}]
  - caption: On r2's connection both sides exchange KEEPALIVE and reach Established. On r1 the session shows local port 179, because r2 opened it.
    send:
      - {from: r1, to: r2, label: KEEPALIVE, color: "#2b8a3e"}
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e"}
    ports: {r1:e1-1: {text: established, tone: ok}, r2:e1-1: {text: established, tone: ok}}
```

Both sides then sent an empty 23-byte `UPDATE`, the **End-of-RIB** marker from Graceful Restart (RFC 4724 §2). It says "my initial routing update is complete". So `total-updates` is already `1`, with zero prefixes advertised. On `r1`, `transport` typically shows `local-port 179` and a high `remote-port`. That means the connection `r2` opened is the one that survived. In a simultaneous open, `r2`'s connection would win anyway (`10.255.0.2 > 10.255.0.1`, RFC 4271 §6.8).

<details class="deeper"><summary>Going deeper: the FSM's events, and why "Active" is the waiting state</summary>

The names mislead almost everyone once. **Connect** is the state where the router is actively
dialling: its TCP SYN is out. **Active** is the state where that attempt failed and the router is
*waiting*: it listens on port 179 for the peer to call in, until the ConnectRetry timer sends it
back to Connect. A peer that toggles between the two is a router calling a number nobody answers.
That is how routers behave in practice, and what this lab shows. The RFC's own state machine is
stricter: a failed attempt in Connect goes to Idle unless the optional DelayOpen timer is running,
and Active is reached mainly from a passive start or a TCP failure in OpenSent (RFC 4271 §8.2.2).

RFC 4271 §8.1 drives the machine with numbered **events**. The ones that matter in practice:

| Event | What happens | Typical transition |
|---|---|---|
| ManualStart (1) | you configure or enable the neighbor | Idle → Connect |
| ConnectRetryTimer_Expires (9) | the retry time passed without a TCP connection (120 s in the RFC and on SR Linux, 30 s on FRR `traditional`) | Active → Connect (try again) |
| Tcp_CR_Acked / TcpConnectionConfirmed (16, 17) | the TCP handshake finished, in either direction | Connect or Active → OpenSent, sending `OPEN` |
| TcpConnectionFails (18) | a RST came back, or the attempt timed out | Connect → Idle in the RFC (Active if DelayOpen is running); OpenSent → Active |
| BGPOpen (19) | a valid `OPEN` arrived | OpenSent → OpenConfirm, sending `KEEPALIVE` |
| KeepAliveMsg (26) | the peer's `KEEPALIVE` arrived | OpenConfirm → Established |
| HoldTimer_Expires (10) | no message for the hold time | any up state → Idle, sending `NOTIFICATION` 4 |
| NotifMsg (25), or any error | the peer refused us, or we refused the peer | any state → Idle |

Every error path leads to **Idle**, and from Idle the router waits before trying again. RFC 4271
calls that optional back-off *DampPeerOscillations*: the RFC's example raises the Idle hold time
from 0 to 120 s after 10 flaps in 5 minutes, and leaves the exact logic to each implementation
(§8.1.1). Either way, a peer with a permanent fault (a wrong AS, say) is retried less often over
time.

A neighbor can also be configured **passive**: it never dials, and only waits in Active for the
other side to connect. Listeners for dynamic peers (in FRRouting (FRR), `bgp listen range`, for example) work
that way, and two passive ends never come up.

In SR Linux the state appears in lower case (`active`, `established`) in `show network-instance default protocols bgp neighbor`, and the counters behind it are in `info from state network-instance default protocols bgp neighbor 10.0.12.1 statistics`.

</details>

<details class="deeper"><summary>Going deeper: reading a session failure from its state</summary>

The state a session is stuck in tells you which layer is broken, before you open a single log:

| Stuck in | What it proves | Usual causes | Where it shows |
|---|---|---|---|
| Idle | BGP isn't even trying | neighbor shut down, no route to the peer address at all, or the back-off timer after repeated failures | the state, and the last error |
| Connect ⇄ Active | TCP never completes | peer not configured, wrong peer address, a filter on port 179, eBGP TTL 1 across more than one hop, wrong source address | a capture: SYN with no answer, or SYN answered by RST |
| OpenSent → Idle, repeating | TCP works, the `OPEN` is refused | wrong `peer-as` (`NOTIFICATION` 2/2), same router ID inside one AS (2/3), hold time 1 or 2 s (2/6) | the last `NOTIFICATION` code and subcode |
| Established, then drops | the session came up and something later killed it | hold timer expired (4/0), maximum prefixes exceeded (6/1), a malformed `UPDATE` (3/x), an operator reset (6/4) | the last `NOTIFICATION`, and the uptime resetting |
| Established, no routes | the session is healthy | no policy yet (RFC 8212), or a policy that matches nothing | the prefix counters |

Three details catch people. A SYN answered by a TCP RST means the peer host is up but no BGP is
listening on 179. And when BGP does run but has no neighbor configured for *your source address*,
it refuses the connection too (closing it straight after the handshake, or resetting it, depending
on the implementation), so a session sourced from the wrong interface looks much like a missing
configuration. And a `NOTIFICATION` is sent by the side that found the problem: when r2 rejects
r1's AS, r1's log says "received 2/2" and r2's says "sent 2/2". On this platform, the `statistics` container counts `NOTIFICATION`s sent and received.

</details>

<details class="deeper"><summary>Going deeper: collisions, router IDs and where BGP came from</summary>

**When a collision is detected.** RFC 4271 §6.8 checks for a collision whenever an `OPEN` arrives
on one connection while the router already has another connection to the same peer in OpenConfirm
(or in OpenSent, if it already knows the peer's identifier). It compares the two BGP Identifiers as
unsigned 32-bit numbers: 10.255.0.2 is `0x0AFF0002`, larger than `0x0AFF0001`. The router with the
higher identifier keeps the connection *it* opened. If the two identifiers are equal, which RFC
6286 allows between different ASes, the connection opened by the router with the larger AS number
wins. The losing connection is closed with `NOTIFICATION` 6/7 (Cease, Connection Collision
Resolution). So whenever a collision is resolved, the surviving connection is the one the
higher-identifier router opened. Without a collision, whichever connection completes first is
used, so the direction you see in a capture also depends on start-up timing.

**Router IDs.** The BGP Identifier looks like an IPv4 address but is just a 32-bit number: it need
not be reachable or even configured on an interface. It must be non-zero and unique inside the AS,
because route reflection and the best-path tie-breaks use it. Task 1 sets the router ID explicitly. Doing so is good practice on every platform: some routers pick one automatically from an interface address, and the ID can then change when that address does.

**Where BGP came from.** Early Internet routing used the Exterior Gateway Protocol (EGP, RFC 904),
which assumed a strict tree of networks with no loops, because it carried no path history. As the
Internet grew into a mesh, that assumption broke. BGP-1 (RFC 1105, 1989) added the AS path so
loops could be detected in any topology; BGP-4 (RFC 1771 in 1995, updated by RFC 4271 in 2006)
added classless prefixes, which is the version every router runs today.

</details>

```quiz
question: "After Task 1, only `r1` ran BGP. Why did `r1` sit in `active` instead of `connect` or `established`?"
choices:
  - text: "Its TCP connection attempts to `10.0.12.1` port 179 were refused, so it waits and listens before retrying"
    correct: true
    why: "With no BGP on `r2`, nothing listens on port 179 and `r2` sends a TCP RST. `r1` falls to Active and retries after ConnectRetry."
  - text: "It was waiting for `r2`'s `OPEN` message"
    why: "Waiting for an `OPEN` is OpenSent, which needs TCP to be up first. Here TCP never connected."
  - text: "The two Hold Times didn't match"
    why: "Hold Times are compared only inside `OPEN` messages, and differing values are negotiated down to the smaller one, never refused."
```

```quiz
question: "Both routers opened TCP at the same time. Which connection survived, and why?"
choices:
  - text: "`r1`'s, because it was configured first"
    why: "Configuration order doesn't matter. The rule only looks at the two BGP Identifiers."
  - text: "`r2`'s, because 10.255.0.2 is the higher BGP Identifier"
    correct: true
    why: "RFC 4271 §6.8: the speaker with the higher BGP Identifier keeps the connection it opened. It fits `r1` showing local port 179: the surviving connection is the one `r2` opened."
  - text: "`r1`'s, because the lower BGP Identifier wins"
    why: "It's the higher Identifier that wins collision resolution. (The lowest router ID only matters as a best-path tie-breaker.)"
```

```quiz
question: "If `r2` were configured with `peer-as 65009`, what would happen when `r1`'s `OPEN` (AS 65001) arrived?"
choices:
  - text: "`r2` would accept it and use AS 65001 for this session"
    why: "BGP never adopts the peer's AS. The configured peer-as must match exactly, which protects against connecting to the wrong network."
  - text: "`r2` would send NOTIFICATION Bad Peer AS and close the session"
    correct: true
    why: "Code 2 (OPEN Message Error), subcode 2 (Bad Peer AS). TCP closes and both sides return to Idle, then retry and fail the same way."
  - text: "The session would come up but carry no routes"
    why: "A session that comes up with no routes points at missing policy (RFC 8212). A wrong AS stops the session before Established."
```

## Explore: every session as a ladder

Capture showed you one link's packets. The lab also records every link at once. The viewer draws
each BGP connection as a ladder: the TCP handshake, every BGP message, and each router's FSM state
beside its lane. On the lab page, click **⛶ Open the viewer**. It opens on its **Experiments** tab,
with the newest connection picked.

A reset is not silent. In our runs, SR Linux's `reset-peer` sent a `NOTIFICATION` with error code 6
(Cease) and subcode 9, **Hard Reset**. RFC 8538 added that subcode for peers that also do Graceful
Restart for `NOTIFICATION`s. Between such peers, any other `NOTIFICATION` lets the receiver keep the
peer's routes while the session restarts. A Hard Reset asks for a full reset instead, routes and all
(RFC 8538 §1, §3). Either way the receiver goes to Idle (RFC 4271 §8.2.2), so both routers start the
handshake over together. Step through what the viewer is about to draw:

```show
title: What reset-peer puts on the ladder
text: Simulated from our recorded resets and RFC 4271; your timings will differ.
start:
  ports: {r1:e1-1: {text: Established, tone: ok}, r2:e1-1: {text: Established, tone: ok}}
simulate:
  - caption: You run reset-peer on r1. r1 sends NOTIFICATION code 6 (Cease), subcode 9 (Hard Reset) and the TCP connection closes. Both routers drop to Idle and remove the routes learned on the session.
    send:
      - {from: r1, to: r2, label: "NOTIFICATION 6/9", color: "#c92a2a", pdu: {proto: BGP NOTIFICATION, Error code: 6 (Cease), Subcode: 9 (Hard Reset)}}
    ports: {r1:e1-1: {text: Idle, tone: muted}, r2:e1-1: {text: Idle, tone: muted}}
  - caption: Both dial within a few milliseconds of each other, so two TCP connections open, one started by each router.
    send:
      - {from: r1, to: r2, label: "SYN :179", color: "#1c7ed6", pdu: {proto: TCP SYN, Source IP: 10.0.12.0, Destination IP: 10.0.12.1, Dst port: "179"}}
      - {from: r2, to: r1, label: "SYN :179", color: "#1c7ed6", at: 0.1, pdu: {proto: TCP SYN, Source IP: 10.0.12.1, Destination IP: 10.0.12.0, Dst port: "179"}}
  - caption: r2's OPEN arrives on the connection r1 opened. 10.255.0.2 is the higher BGP Identifier, so r1 gives that connection up. In our runs SR Linux closed it with a plain TCP FIN, not a NOTIFICATION.
    send:
      - {from: r1, to: r2, label: "FIN (r1's conn)", color: "#868e96"}
    ports: {r1:e1-1: {text: OpenSent, tone: warn}, r2:e1-1: {text: OpenSent, tone: warn}}
  - caption: On the connection r2 opened, an OPEN each way and a KEEPALIVE each way bring both routers to Established, about 20 ms after the SYN in our runs.
    send:
      - {from: r1, to: r2, label: "OPEN, KEEPALIVE", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "OPEN, KEEPALIVE", color: "#2b8a3e", at: 0.2}
    ports: {r1:e1-1: {text: Established, tone: ok}, r2:e1-1: {text: Established, tone: ok}}
  - caption: Seconds later each side sends an empty UPDATE, the End-of-RIB marker. From then on a KEEPALIVE each way about every 30 s keeps the 90 s hold timers from expiring.
    send:
      - {from: r1, to: r2, label: "UPDATE (End-of-RIB)", color: "#2b8a3e"}
      - {from: r2, to: r1, label: "UPDATE (End-of-RIB)", color: "#2b8a3e", at: 0.3}
```

1. Reset the session from `r1`:

   ```on:r1
   tools network-instance default protocols bgp neighbor 10.0.12.1 reset-peer
   ```

   The connection that was up ends with a `NOTIFICATION` **Cease: hard reset** from `r1`. Within a few
   seconds the list has new connections. The one whose pill says **Established** is the new session.
   Read its ladder top to bottom: `TCP SYN`, `SYN-ACK`, an `OPEN` each way, a `KEEPALIVE`
   each way, then an empty `UPDATE` each way, the **End-of-RIB** markers (RFC 4724). The states beside
   the lanes follow the diagram above: **Connect**, **OpenSent**, **OpenConfirm**, **Established**. In
   our runs the session was Established about 20 ms after the `SYN`, and the End-of-RIB markers
   followed 3.5 to 5.1 s later; the times vary from run to run.

2. Click the first `OPEN`. The right-hand side shows **My AS**, **Hold time** (90 s, SR Linux's
   default) and **BGP identifier**; **Full decode** shows the capabilities too.

3. Look for a connection opened at the same moment that is **closed** with no session on it. In two
   of our three resets both routers opened a connection within a few milliseconds. In each, `r1`
   closed the one it had opened with a `TCP FIN` as soon as `r2`'s `OPEN` arrived on it, and the
   session ran on the connection `r2` opened. `r2`'s BGP identifier (`10.255.0.2`) is the higher, so
   its connection is kept (RFC 4271 §6.8). Whether both routers try at once depends on timing.

4. Leave the viewer open on the Established session. A `KEEPALIVE` goes each way about every 30 s:
   a third of the 90 s hold time.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-fsm-session
```

## Security lens

- An unauthenticated BGP TCP session can be reset by an attacker who injects a spoofed TCP `RST` or hijacks port 179 from off-path or on-link.
- A misconfigured or spoofed peer on the same subnet could establish a session if peering addresses and AS numbers are predictable.
- Notice it: unexpected session flaps or `NOTIFICATION` counters in `info from state network-instance default protocols bgp neighbor 10.0.12.1 statistics`.
- Stop it: protect BGP TCP sessions with TCP Message Digest 5 (TCP-MD5) or TCP Authentication Option (TCP-AO) and Generalized TTL Security Mechanism (GTSM, RFC 5082), covered in `inet-session-hardening`.

## Further consideration

1. eBGP sets the IP TTL to `1` by default. What happens if two eBGP peers try to peer between their `/32` loopbacks without configuring multihop, and why is TTL `1` a useful default?
2. Suppose AS 65001 is acquired and must renumber to AS 65900 without dropping `r1–r2` traffic. How do `local-as`, `replace-peer-as`, and `prepend-local-as` let you migrate one side at a time without triggering `AS_PATH` loop detection?
3. A peer you can't fix keeps sending the wrong ASN, so the session goes from OpenSent back to Idle again and again. What does each retry cost the two routers, and how does a back-off such as RFC 4271's DampPeerOscillations (§8.1.1) change that?

## Reference

- [RFC 4271 §4.1, §4.2, §6.8, §8, §8.1, §8.2.2, §10](https://www.rfc-editor.org/rfc/rfc4271#section-8): the common header and OPEN message, connection collision detection, the BGP FSM with its events, transitions and DampPeerOscillations (Going deeper), and ConnectRetry defaults
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492): Capabilities Advertisement with BGP-4
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793): BGP Support for Four-Octet Autonomous System (AS) Number Space
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): BGP peer-groups, neighbors, and operational state
- [RFC 6286](https://www.rfc-editor.org/rfc/rfc6286): AS-wide unique BGP Identifier and the equal-identifier collision rule (Going deeper)
- [FRR BGP documentation, `bgp listen range`](https://docs.frrouting.org/en/latest/bgp.html): passive listeners for dynamic peers
- [RFC 8538 §1, §3, §8](https://www.rfc-editor.org/rfc/rfc8538): the Hard Reset Cease subcode (9) and Graceful Restart for `NOTIFICATION` messages
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486#section-3): Cease subcodes, including 7 (Connection Collision Resolution)
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724#section-2): the End-of-RIB marker
- [RFC 5082 §1](https://www.rfc-editor.org/rfc/rfc5082#section-1): eBGP's TTL 1 convention, and the Generalized TTL Security Mechanism
