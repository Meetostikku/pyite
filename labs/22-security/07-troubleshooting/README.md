# Network security troubleshooting

## Scenario

You look after a small office secured the way this module built it: an 802.1X port for each desk,
an intrusion detection system (IDS) on a copy of the switch's uplink, and a zone firewall in front
of the servers. Three tickets are waiting, and the change log says only "RADIUS server rebuilt from
the head office template (last week)", "IDS rules updated (Tuesday)" and "firewall rule set tidied
up (last night)".

1. **Ticket 1, the help desk:** "alice can't get on the network at her desk. Her password is right:
   we reset it twice. It started when the Remote Authentication Dial-In User Service (RADIUS)
   server was rebuilt."
2. **Ticket 2, security:** "The authorised pentest scans srv1 from pc1 (the **Pentest: SYN scan of
   srv1** test, synchronise (SYN) packets to common ports). The pentester says it ran; the IDS raised nothing."
3. **Ticket 3, the users:** "srv1's web site doesn't load from the staff Local Area Network (LAN) since last night. Ping
   to srv1 fails too."

Work Ticket 1 first: until pc1 is on the network, the other two can't be reproduced from it.

| Node | Role | Interface | Address |
|---|---|---|---|
| `pc1` | staff laptop, 802.1X supplicant as `alice`, Media Access Control (MAC) address `02:00:00:00:00:10` | eth1 | `192.168.10.10/24` |
| `sw1` | access switch, 802.1X authenticator (hostapd) on eth2; eth1 uplink to fw, mirrored to eth3; eth4 radius | br0 | `192.168.10.2/24` |
| `radius` | FreeRADIUS, users `alice` and `bob` | eth1 | `192.168.10.5/24` |
| `ids` | Suricata on the mirror (no address on its sensor port) | eth1 | none |
| `fw` | zone firewall (nftables on FRR) | eth1, eth2 | `192.168.10.1/24`, `192.168.20.1/24` |
| `srv1` | web server, Transmission Control Protocol (TCP) 80 and 443; Secure Shell (SSH) for server admins only | eth1 | `192.168.20.10/24` |

The design you must keep:

| Policy | Where you met it |
|---|---|
| pc1's port is locked; it opens only for a MAC address hostapd has authorized | `security-access-control-dot1x` |
| Suricata alerts on a SYN scan of the server network (rule 1000002) and on staff requests for srv1's admin pages (rule 1000001) | `security-detection-rules` |
| From the staff LAN, srv1 is reachable on web ports and by ping only; everything else is dropped and logged | `security-firewalls-zones`, `security-firewalls-logging` |

You may change any device, but you may not close a ticket by switching a control off: the port stays
locked, the rules stay, and the firewall's default deny stays. The test passwords and secrets are in
the nodes' own files.

## Concepts for this lab

This lab teaches no new protocol. It uses the module's earlier labs, and adds a way to work.

### Follow the path, device by device

<!-- leak-ok: wpa_cli -->

Every control in this office is a chain of devices, and each link in the chain keeps its own
evidence. The fastest way to a cause is to find the **first device that didn't do what the next one
expected**, by reading each one's evidence in order, rather than guessing at the end.

| Chain | Each device's evidence |
|---|---|
| an 802.1X login: supplicant → switch → RADIUS server | `wpa_cli status`; hostapd's log and `hostapd_cli all_sta` (its counters of requests sent and answers received); the RADIUS server's log; a capture of User Datagram Protocol (UDP) port 1812 between them |
| a detection: wire → mirror → sensor → rule → alert | the mirror's counters (`tc -s filter show`); a capture on the sensor port; Suricata's `eve.json` (did it see the flow?) and `suricata.log` (did the rules load?); `fast.log` |
| a connection through a firewall: client → firewall → server, and back | the rule counters (`nft list ruleset`); the drop log (`tcpdump -lni nflog:1`); `conntrack -L`; a capture on each side |

```mermaid
flowchart LR
  S[symptom] --> C{which device saw it last?}
  C -->|evidence on both sides| N[next device along]
  N --> C
  C -->|seen in, not out| D[that device decided: read its configuration as it reads it]
```

### "Didn't see it" or "saw it and didn't match"

For a sensor, these are different faults with different fixes. If the packets never reached it,
the problem is the copy (mirror, cabling, a port that never forwarded them). If they reached it and
nothing matched, the problem is a rule. Prove which before editing anything: a capture on the sensor
port and Suricata's own flow events answer it in a minute.

### A connection has two directions

A firewall that lets the first packet through has done half the job. The reply has its own source
and destination, arrives on another interface, and meets the same chain. When a connection times
out, look at the counters for *both* directions, and ask what the firewall does with a packet that
belongs to a connection it already allowed.

### One change at a time

Change one thing, test, and note what changed. If it didn't help, undo it before trying the next
idea: a second change on top of a wrong first one makes a new fault.

## Part 1 — Ticket 1: alice can't log in

```show
title: Where does a login stop?
text: Simulated. The chain an 802.1X login crosses, and the evidence at each hop.
simulate:
  - caption: pc1's supplicant sends EAPOL-Start. sw1 hears it on eth2 and asks for an identity.
    send:
      - {from: pc1, to: sw1, label: "EAPOL-Start", color: "#2b8a3e"}
      - {from: sw1, to: pc1, label: "EAP-Req/Identity", color: "#1c7ed6", at: 0.8}
  - caption: pc1 answers alice. sw1 must now ask the RADIUS server; its log and counters show whether it sent the request and whether anything came back.
    send:
      - {from: pc1, to: sw1, label: "EAP-Resp: alice", color: "#2b8a3e"}
      - {from: sw1, to: radius, label: "Access-Request", color: "#e8590c", at: 0.8}
  - caption: The server's log shows whether the request arrived, and what it decided. No answer at all and an Access-Reject point to very different causes.
    send:
      - {from: radius, to: sw1, label: "Accept? Reject? nothing?", color: "#868e96"}
```

Start at pc1, run **pc1: supplicant status**, **sw1: 802.1X sessions and pc1's port** and **radius:
last log lines** in **Tests**, and read each device's log in full.

**Predict.** An Access-Reject and no answer at all both leave pc1 unauthorized. Which of hostapd's
counters, and which line in the server's log, would tell the two apart?

**Task 1.** Get alice logged in on pc1 with her own credentials, with pc1's port still locked.

## Part 2 — Ticket 2: the scan nobody saw

```show
title: Saw it, or matched it?
text: Simulated. Two questions to answer separately.
simulate:
  - caption: The scan's SYNs leave pc1, cross sw1 and go out of eth1 to fw. The egress hook copies each one to eth3.
    send:
      - {path: [pc1, sw1, fw, srv1], label: "SYN ×12", color: "#c92a2a"}
      - {from: sw1, to: ids, label: "copies", color: "#7048e8", at: 0.7}
  - caption: Question one, did ids receive them? A capture on ids eth1 and Suricata's flow events answer it. Question two, did a rule match? That's the rule, read exactly as Suricata reads it.
    send:
      - {from: sw1, to: ids, label: "SYN copy", color: "#7048e8", drop: "seen? matched?"}
```

Run the pentest test with a capture on ids's sensor port, and look at what Suricata wrote about
pc1's flows (`jq` on `eve.json`, filtered on `src_ip`). Then read rule 1000002 against what the
scan's packets are.

**Predict.** If ids received the scan's packets, which of Suricata's files proves it without any
rule? And if it didn't, where would you look next?

**Task 2.** Make the pentest scan raise the scan alert on ids, without changing what the scan does.

## Part 3 — Ticket 3: the web site times out

```show
title: Both directions through fw
text: Simulated. A request and its reply meet the same forward chain.
simulate:
  - caption: pc1's SYN to srv1 port 80 enters fw on eth1 and leaves on eth2. A rule for the staff LAN to srv1's web ports decides.
    send:
      - {path: [pc1, sw1, fw, srv1], label: "SYN :80", color: "#e8590c"}
  - caption: srv1's SYN-ACK enters fw on eth2 and leaves on eth1. Which rule decides this packet?
    send:
      - {path: [srv1, fw], label: "SYN-ACK", color: "#c2255c", drop: "which rule?"}
```

Watch fw while pc1 tries: the counters in **fw: ruleset with counters** before and after one
**pc1 browses srv1**, and the drop log (`timeout 20 tcpdump -lni nflog:1` on fw).

**Predict.** If fw dropped pc1's first packet, which counter would stay at zero? If it dropped a
later packet of the same connection, what would the counters and the drop log show instead?

**Task 3.** Make srv1's web site, and ping, work from the staff LAN again, without opening srv1 to
anything else from the staff LAN.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-troubleshooting
```

## Further consideration

1. Each ticket was caused by a change that "looked right". What check, run before or right after
   each change, would have caught it?
2. Ticket 1 had a symptom on pc1 but a cause elsewhere. Which log would you ship to a central
   collector to see that kind of fault for every desk at once?
3. The IDS was silent for days and nobody noticed. How would you notice a detection that stops
   working, rather than a missing alert?

## Reference

- [hostapd.conf](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): the authenticator's settings (Ticket 1)
- [FreeRADIUS: radiusd(8)](https://freeradius.org/radiusd/man/radiusd.html): running and debugging the server (Ticket 1)
- [Suricata user guide: rules format](https://docs.suricata.io/en/latest/rules/intro.html) and [flow keywords](https://docs.suricata.io/en/latest/rules/flow-keywords.html) (Ticket 2)
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct state` (Ticket 3)
