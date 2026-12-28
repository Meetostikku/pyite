# Stage-card fixture for pdu.spec.mjs

Test input only, not course content: the stage card bgp-reading-sessions-and-ribs carried before its scene
card (#1289). pdu.spec serves it in place of that lesson's workbook.

```show
title: From Idle to Established, and a hold timer running out
text: Step through one eBGP session coming up, carrying a route, and failing silently.
simplifies: One eBGP session on a direct link, without a connection collision. Timers are shortened to steps, capabilities are not shown, and only one route is exchanged.
stage:
  nodes:
    r1: {at: [40, 60], label: "AS 65001, id 10.255.0.1"}
    r2: {at: [420, 60], label: "AS 65002, id 10.255.0.2"}
  links: [{r1-r2: "eBGP, TTL 1"}]
start:
  ports:
    r1:r2: {text: Connect, tone: warn}
    r2:r1: {text: Active, tone: warn}
tables:
  "What each OPEN carried":
    columns: [router, my AS, BGP Identifier, hold time]
    rows: []
  "r1's RIBs for 203.0.113.0/24":
    columns: [RIB, entry]
    rows: []
simulate:
  - caption: r2 was configured first and its own TCP attempt failed, so it waits in Active, listening on port 179. Now r1 opens a TCP connection with destination port 179 and a random source port (SYN, SYN-ACK, ACK).
    send:
      - {from: r1, to: r2, label: "TCP SYN, dst port 179", pdu: {proto: TCP SYN, Source port: 51544 (random), Destination port: 179, Seq: x}, tag: [Destination port]}
      - {from: r2, to: r1, label: TCP SYN-ACK, at: 0.8, pdu: {proto: TCP SYN-ACK, Source port: 179, Destination port: 51544, Seq: y, Ack: x+1}, new: [Ack], tag: [Source port, Ack]}
      - {from: r1, to: r2, label: TCP ACK, at: 1.6, pdu: {proto: TCP ACK, Source port: 51544, Destination port: 179, Seq: x+1, Ack: y+1}, tag: [Ack]}
  - caption: TCP is up, so each router sends an OPEN with its AS number, BGP Identifier and proposed Hold Time, and moves to OpenSent.
    send:
      - from: r1
        to: r2
        label: OPEN AS65001 hold 90
        color: "#1c7ed6"
        pdu: {proto: BGP OPEN, Version: 4, My AS: 65001, Hold time: 90 s, BGP ID: 10.255.0.1}
        tag: [My AS, Hold time]
      - from: r2
        to: r1
        label: OPEN AS65002 hold 180
        color: "#1c7ed6"
        pdu: {proto: BGP OPEN, Version: 4, My AS: 65002, Hold time: 180 s, BGP ID: 10.255.0.2}
        tag: [My AS, Hold time]
    ports:
      r1:r2: {text: OpenSent, tone: warn}
      r2:r1: {text: OpenSent, tone: warn}
    tables: {"What each OPEN carried": {set: [[r1, 65001, 10.255.0.1, 90 s], [r2, 65002, 10.255.0.2, 180 s]]}}
  - caption: Each OPEN is acceptable (the AS each side expects, different identifiers), so each router agrees on the smaller hold time, 90 seconds, sends a KEEPALIVE and waits in OpenConfirm. When the peer's KEEPALIVE arrives, the session is Established.
    send:
      - {from: r1, to: r2, label: KEEPALIVE, color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes, Body: none (header only)}}
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e", pdu: {proto: BGP KEEPALIVE, Length: 19 bytes, Body: none (header only)}}
    ports:
      r1:r2: {text: Established, tone: ok}
      r2:r1: {text: Established, tone: ok}
  - caption: Now routes flow. r2 sends an UPDATE for 203.0.113.0/24 with AS_PATH 65002 and NEXT_HOP 192.0.2.2. r1 keeps it in its Adj-RIB-In, its import policy accepts it, and with no other path it becomes best in the Loc-RIB.
    send:
      - from: r2
        to: r1
        label: UPDATE 203.0.113.0/24
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE, Withdrawn: none, ORIGIN: IGP, AS_PATH: 65002, NEXT_HOP: 192.0.2.2, NLRI: 203.0.113.0/24}
        new: [NLRI]
        tag: [NLRI, AS_PATH, NEXT_HOP]
    tables: {"r1's RIBs for 203.0.113.0/24": {set: [[Adj-RIB-In, "AS_PATH 65002, NEXT_HOP 192.0.2.2"], [Loc-RIB, "best, installed"]]}}
  - caption: With nothing new to say, each router sends a KEEPALIVE every 30 seconds, a third of the hold time. Each KEEPALIVE or UPDATE that arrives restarts the receiver's 90-second hold timer.
    send:
      - {from: r1, to: r2, label: KEEPALIVE, color: "#2b8a3e"}
      - {from: r2, to: r1, label: KEEPALIVE, color: "#2b8a3e", at: 0.4}
  - caption: r2's BGP process hangs, but the link stays up, so TCP notices nothing. No KEEPALIVE reaches r1 for 90 seconds, its hold timer expires, and r1 sends a NOTIFICATION (code 4, Hold Timer Expired), closes the session and withdraws the route.
    send:
      - from: r1
        to: r2
        label: NOTIFICATION 4
        color: "#c92a2a"
        drop: never read
        pdu: {proto: BGP NOTIFICATION, Error code: 4 (Hold Timer Expired), Subcode: 0}
        new: [Error code]
    ports:
      r1:r2: {text: Idle, tone: muted}
      r2:r1: {text: hung, tone: bad}
    tables: {"r1's RIBs for 203.0.113.0/24": {del: [Adj-RIB-In, Loc-RIB]}}
```
