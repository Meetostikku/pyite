# The BGP finite-state machine and session establishment

## Scenario

Two independent networks — **Autonomous System (AS) 65001** (`r1`) and **AS 65002** (`r2`) — run FRRouting (FRR) on Linux and connect over a point-to-point `/31` peering link (`r1–r2`). Every interface is up, so `r1` can ping `r2` across `10.0.12.0/31`, but no Border Gateway Protocol (BGP) is configured yet. Your job is to bring up an External Border Gateway Protocol (eBGP) session and watch how two peers negotiate parameters on the wire.

| Node | Platform | Role / AS | Loopback | Peering interface |
|---|---|---|---|---|
| `r1` | FRR | Border router, AS 65001 | `10.255.0.1/32` (`lo`) | `eth1` `10.0.12.0/31` → `r2` |
| `r2` | FRR | Border router, AS 65002 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.12.1/31` → `r1` |

## Concepts for this lab

Inside one organization, an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS) floods a full link map to every router. Between two separate organizations — called **Autonomous Systems (ASes)**, each identified by an **Autonomous System Number (ASN)** such as `65001` — operators will not share internal maps. They need policy control at the border and loop prevention without seeing inside each other's networks.

BGP version 4 (Request for Comments (RFC) 4271) solves this as a **path-vector** protocol. Every route carries the ordered list of ASNs it has crossed (`AS_PATH`); if a router sees its own ASN come back, it rejects the route. Think of international mail: each country stamps a mailbag at its border, so a bag returning with your own stamp proves it went in a circle. The analogy stops at the data plane — BGP stamps *route advertisements*, not user packets.

Unlike OSPF or IS-IS, BGP does not auto-discover neighbors with multicast. You configure each peer's Internet Protocol (IP) address and ASN by hand, and the two routers open a **Transmission Control Protocol (TCP)** connection to port **179** (RFC 4271 §1). TCP handles delivery, ordering, and retransmission, so BGP stays silent once synchronized. By operational convention (noted in RFC 5082 §1), eBGP sends TCP segments with an IP Time to Live (TTL) of `1` so sessions only form across a directly connected link unless multihop is configured.

Every BGP message begins with the same **19-byte common header** (RFC 4271 §4.1): a 16-byte `Marker` (all `0xff`), a 2-byte total `Length`, and a 1-byte `Type` (`1` = BGP OPEN Message (`OPEN`), `2` = `UPDATE`, `3` = `NOTIFICATION`, `4` = `KEEPALIVE`). Right after TCP connects, each peer sends an **`OPEN`** message (RFC 4271 §4.2) carrying five fields:

```figure
type: header
title: BGP common header (RFC 4271 §4.1), the start of every BGP message
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "Sixteen bytes of 1s, a framing marker kept from old authentication"}
  - {name: Length, bits: 16, about: "Total message length in bytes, header included"}
  - {name: Type, bits: 8, about: "Message type: 1 OPEN, 2 UPDATE, 3 NOTIFICATION, 4 KEEPALIVE", highlight: true}
```
```figure
type: header
title: BGP OPEN message body (RFC 4271 §4.2), sent by r1
fields:
  - {name: Version, bits: 8, value: 4, about: "BGP protocol version, always 4"}
  - {name: My Autonomous System, short: My AS, bits: 16, value: 65001, about: "The sender's AS number (23456 if it needs 4 bytes)", highlight: true}
  - {name: Hold Time, bits: 16, value: 180, about: "Seconds the sender proposes to wait between messages"}
  - {name: BGP Identifier, bits: 32, value: "10.255.0.1", about: "The sender's router ID", highlight: true}
  - {name: Optional Parameters Length, short: Opt Parm Len, bits: 8, about: "Length in bytes of the optional parameters"}
  - {name: Optional Parameters, bits: var, about: "Capabilities the sender supports, as type-length-value entries"}
```

- **Version (`4`):** BGP-4.
- **My AS (16 bits):** The sender's ASN (`23456` / `AS_TRANS` if the sender uses a 4-byte ASN above `65535`).
- **Hold Time (16 bits):** Proposed maximum seconds between messages (`180` s by default on FRR with `frr defaults traditional`; many other routers use `90`).
- **BGP Identifier (32 bits):** The sender's unique router ID (`10.255.0.1` on `r1`, `10.255.0.2` on `r2`).
- **Optional Parameters:** Type-Length-Value (TLV) **Capabilities** (RFC 5492), such as `MP_BGP` (Code `1`, Multiprotocol Extensions), `ROUTE_REFRESH` (Code `2`), `GRACEFUL_RESTART` (Code `64`), and `4-OCTET_ASN` (Code `65`, RFC 6793).

Walk through a concrete `OPEN` exchange on `r1–r2`: `r1` sends `Version = 4`, `My AS = 65001`, `Hold Time = 180`, `BGP Identifier = 10.255.0.1`, and its capability list; `r2` answers with `My AS = 65002`, `Hold Time = 180`, and `BGP Identifier = 10.255.0.2`. Each peer compares the received `My AS` against its configured `remote-as`, checks that the remote `BGP Identifier` is non-zero and not equal to its own, and computes the intersection of advertised capabilities. If one side advertises a capability the other does not support, the unsupported capability is simply not used (or, if required, rejected with `NOTIFICATION` Code `2`, Subcode `7`, RFC 5492 §5).

Before routes move, both peers walk through BGP's six-state **Finite State Machine (FSM)** (RFC 4271 §8). Whenever a speaker detects a fatal error — such as a mismatched ASN (`NOTIFICATION` Code `2`, Subcode `2`, Bad Peer AS) or an operator shutdown (`NOTIFICATION` Code `6`, Subcode `2`, Administrative Shutdown, RFC 4486) — it transmits a `NOTIFICATION` message containing the Error Code, Error Subcode, and offending bytes, closes TCP immediately, and drops back to `Idle`.

If both routers initiate TCP to port `179` at once, they resolve the **connection collision** in `OpenConfirm` (RFC 4271 §6.8): the speaker with the **higher** 32-bit BGP Identifier keeps the TCP connection *it* initiated and closes the other with `NOTIFICATION` Cease / Connection Collision Resolution (Code `6`, Subcode `7`, RFC 4486). Once `Established`, Graceful Restart-capable peers immediately send an empty 23-byte `UPDATE` called the **End-of-RIB (EoR)** marker (RFC 4724 §2) signalling that initial table sync is complete.

In FRR's `show bgp summary`, a healthy session shows a climbing `Up/Down` time and a prefix count (or a word in brackets) under `State/PfxRcd`, whereas a misconfigured or unreachable peer shows `never` and a state such as `Active` or `Connect` in that column. For the full wire formats and `NOTIFICATION` code table, see `bgp-reading-sessions-and-ribs`.

## Before you start

- `routing-static-frr`: Internet Protocol (IP) forwarding, longest-prefix match, and reading packet captures.

## How a BGP session comes up

Before any routes move over TCP port `179`, `r1` and `r2` walk through the six-state **Finite State Machine (FSM)** (RFC 4271 §8):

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
- **Connect:** `r1` sends a TCP Synchronize (SYN) to `10.0.12.1:179` and waits for the handshake.
- **Active:** TCP failed (for example, `r2` is not listening yet), so `r1` listens while waiting for `ConnectRetry` (default 120 seconds, RFC 4271 §10) before retrying. A peer stuck in `Active` almost always means missing config, a firewall, or broken reachability.
- **OpenSent:** TCP is up; `r1` sent an `OPEN` carrying AS `65001`, its proposed Hold Time, router-id `10.255.0.1`, and capabilities, and waits for `r2`'s `OPEN`.
- **OpenConfirm:** `r1` validated `r2`'s `OPEN` (matching `remote-as 65002`, valid Hold Time, distinct router-id), sent a `KEEPALIVE`, and waits for `r2`'s `KEEPALIVE` (or a `NOTIFICATION` error).
- **Established:** Both sides confirmed, and `UPDATE` messages can now flow.

```show
title: eBGP session establishment (TCP, OPEN, KEEPALIVE)
text: Simulate traces the FSM handshake between AS65001 (r1) and AS65002 (r2).
simulate:
  - {from: r1, to: r2, label: "TCP SYN :179", at: 0, speed: 500, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "TCP SYN-ACK", at: 0.8, speed: 500, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "OPEN AS65001 (id .1)", at: 1.8, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "OPEN AS65002 (id .2)", at: 2.2, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "KEEPALIVE", at: 3.4, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "KEEPALIVE", at: 3.6, color: "#2b8a3e"}
  - {from: r1, to: r2, label: "UPDATE (End-of-RIB)", at: 4.8, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "UPDATE (End-of-RIB)", at: 5.1, color: "#2b8a3e"}
```

**Predict:** After you configure BGP on `r1` alone (before touching `r2`), which FSM state will `r1` sit in? Once both routers are configured, which router-id (`10.255.0.1` vs `10.255.0.2`) will win if both open TCP at once?

**Task 1.** On `r1`, configure BGP for AS 65001 with router-id `10.255.0.1`, create peer group `ebgp` with `remote-as 65002`, and add neighbor `10.0.12.1` to it. With `frr defaults traditional`, every IPv4 neighbor is active for Internet Protocol version 4 (IPv4) unicast without another line:

```on:r1
configure terminal
router bgp 65001
 bgp router-id 10.255.0.1
 neighbor ebgp peer-group
 neighbor ebgp remote-as 65002
 neighbor 10.0.12.1 peer-group ebgp
end
show bgp summary
```

`r1` alone can't finish the handshake: `10.0.12.1` shows `never` under `Up/Down` and `Active` under
`State/PfxRcd`.

**Task 2.** Configure the mirror image on `r2` (AS 65002, router-id `10.255.0.2`, `remote-as 65001`, neighbor `10.0.12.0`):

```on:r2
configure terminal
router bgp 65002
 bgp router-id 10.255.0.2
 neighbor ebgp peer-group
 neighbor ebgp remote-as 65001
 neighbor 10.0.12.0 peer-group ebgp
end
```

Verify the session state, transport ports, and capabilities on `r1`:

```on:r1
show bgp summary
show bgp neighbors 10.0.12.1
```

```vendors
ios-xe:
  cmd: |
    show bgp ipv4 unicast summary
    show bgp ipv4 unicast neighbors 10.0.12.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: |
    show bgp summary
    show bgp neighbor 10.0.12.1
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

You should see `10.0.12.1` with an `Up/Down` time and `(Policy)` under `State/PfxRcd` and `PfxSnt`:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002         3         3        0    0    0 00:00:10     (Policy) (Policy) N/A
```

Read every column of that table: `Neighbor` and `AS` identify the remote peer; `V` is the BGP
version (`4`); `MsgRcvd` and `MsgSent` count messages each way (here one `OPEN`, one `KEEPALIVE`
and one `UPDATE`); `TblVer` is the version of the BGP table last sent to this peer; `InQ` and
`OutQ` are messages waiting to be processed or sent; `Up/Down` is how long the session has been in
its current state. `State/PfxRcd` shows the FSM state while the session is down, and once it's
`Established`, the number of prefixes accepted from the peer; `PfxSnt` counts prefixes sent.

`(Policy)` is FRR applying RFC 8212: an eBGP session with no import or export policy exchanges no
routes at all, so a new peer can't leak or accept the whole table by accident. The session is up;
routes will flow once `bgp-ebgp-fundamentals-export-rib-frr` and
`bgp-ebgp-fundamentals-import-rfc8212-frr` add policies.

`show bgp neighbors 10.0.12.1` gives the detail behind that line:

```text
  BGP version 4, remote router ID 10.255.0.2, local router ID 10.255.0.1
  BGP state = Established, up for 00:00:11
  Hold time is 180 seconds, keepalive interval is 60 seconds
  Neighbor capabilities:
    4 Byte AS: advertised and received
    Extended Message: advertised and received
    Route refresh: advertised and received
    Enhanced Route Refresh: advertised and received
    Address Family IPv4 Unicast: advertised and received
    Graceful Restart Capability: advertised and received
  …
  Message statistics:
                         Sent       Rcvd
    Opens:                  1          1
    Updates:                1          1
    Keepalives:             1          1
Local host: 10.0.12.0, Local port: 179
Foreign host: 10.0.12.1, Foreign port: 46998
```

`Address Family IPv4 Unicast` is the Multiprotocol Extensions capability (`MP_BGP`, Code `1`) for
IPv4 unicast; `Extended Message` (RFC 8654) allows messages longer than 4,096 bytes; FRR also
advertises a few capabilities of its own, such as its host name.

Open **Capture** on `r1–r2`, pick the **BGP** preset, and run `clear bgp 10.0.12.1` on `r1` to reset
the session and inspect the `OPEN` fields (**My AS**, **Hold Time**, **BGP Identifier**, and
**Capabilities**).

### What happened

While only `r1` was configured, `r2` refused port 179 with a TCP Reset (`RST`), leaving `r1` cycling in `Active`. Once `r2` came up, both routers exchanged `OPEN` and `KEEPALIVE` messages and reached `established`.

Both sides then sent an empty `UPDATE` called the **End-of-RIB** (End of Routing Information Base) marker from Graceful Restart, so `Updates` is already `1` each way with zero prefixes advertised. On `r1`, `Local port: 179` and a high `Foreign port` show that the connection `r2` opened is the one that survived; in a simultaneous open, `r2`'s connection would win anyway (`10.255.0.2 > 10.255.0.1`, RFC 4271 §6.8).

<details class="deeper"><summary>Going deeper: connection collisions, `OPEN` capabilities, and BGP history</summary>

Early Internet routing used the Exterior Gateway Protocol (EGP, RFC 904), which required a strict tree with no cycles because it carried no path history. BGP replaced EGP precisely to allow arbitrary meshes between ASes.

**`OPEN` Capabilities (RFC 5492):** Inside `OPEN` Optional Parameters, each speaker advertises Type-Length-Value (TLV) Capabilities: `MP_BGP` (Multi-Protocol BGP), `ROUTE_REFRESH` (re-request routes without dropping TCP), `GRACEFUL_RESTART`, and `4-OCTET_ASN` (RFC 6793, Capability Code 65, supporting 32-bit AS numbers beyond 65535).

**Connection collision resolution (RFC 4271 §6.8):** When both routers initiate TCP to port 179 at once and detect a collision in `OpenConfirm`, the speaker with the **higher** 32-bit BGP Identifier (router-id) keeps the TCP connection it initiated, closing the other with `NOTIFICATION` Cease / Connection Collision Resolution (code 6, subcode 7).

**eBGP TTL:** By operational convention (RFC 5082 §1), eBGP sets IP Time to Live (TTL) to `1` by default, so peering between `/32` loopbacks fails unless multihop is configured.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-fsm-session-frr
```

## Security lens

- An unauthenticated BGP TCP session can be reset by an attacker who injects a spoofed TCP `RST` or hijacks port 179 from off-path or on-link.
- A misconfigured or spoofed peer on the same subnet could establish a session if peering addresses and AS numbers are predictable.
- Notice it: unexpected session flaps, or `Notifications` and `Last reset` in `show bgp neighbors 10.0.12.1`.
- Stop it: protect BGP TCP sessions with TCP Message Digest 5 (TCP-MD5) or TCP Authentication Option (TCP-AO) and Generalized TTL Security Mechanism (GTSM, RFC 5082), covered in `inet-session-hardening`.

## Further consideration

1. eBGP sets IP Time to Live (TTL) to `1` by default. What happens if two eBGP peers try to peer between their `/32` loopbacks without configuring multihop, and why is TTL `1` a useful default?
2. Suppose AS 65001 is acquired and must renumber to AS 65900 without dropping `r1–r2` traffic. How does FRR's `neighbor … local-as 65900 no-prepend replace-as` let you migrate one side at a time without triggering `AS_PATH` loop detection?

## Reference

- [RFC 4271 §4.2, §6.8, §8, §10](https://www.rfc-editor.org/rfc/rfc4271#section-8): OPEN messages, connection collision detection, BGP FSM, and ConnectRetry defaults
- [RFC 5492](https://www.rfc-editor.org/rfc/rfc5492): Capabilities Advertisement with BGP-4
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793): BGP Support for Four-Octet Autonomous System (AS) Number Space
- [FRR documentation: BGP](https://docs.frrouting.org/en/latest/bgp.html): peer groups, neighbors, `show bgp summary` and `bgp ebgp-requires-policy`
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): default eBGP route propagation behavior without policies
