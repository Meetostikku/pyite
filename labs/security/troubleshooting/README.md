# Network security troubleshooting

## Introduction

**What this lab is.** A defense that is built is not yet a defense that works. This lab teaches no
new protocol. It gives you a small office secured the way this module built it, three tickets, and a
way to work: follow the path device by device, and fix a fault without switching a control off.

**Recap.** `security-reading-threat-model` told the module's story, and each lab since told the
story of its own protocol. This lab adds no new one: it puts them to work together.

**Where this lab fits.** The last lab of the Network security module. It uses the 802.1X port of
`security-access-control-dot1x`, the sensor and rules of `security-detection-mirroring` and
`security-detection-rules`, and the zone firewall of `security-firewalls-zones` and
`security-firewalls-logging`.

## Before you start

Do the other labs of this module first. This lab assumes that you can:

- follow an 802.1X login from the laptop through the switch to the authentication server, and say what
  opens the port;
- mirror a port to a sensor, read what the sensor records, and read a Suricata rule;
- read an nftables zone policy with its counters, and listen to its drop log.

## Scenario

You look after a small office secured the way this module built it: an 802.1X port for each desk,
an intrusion detection system (IDS) on a copy of the switch's uplink, and a zone firewall in front
of the servers. Three tickets are waiting. The change log has three lines:

- "Remote Authentication Dial-In User Service (RADIUS) server rebuilt from the head office template
  (last week)"
- "IDS rules updated (Tuesday)"
- "firewall rule set tidied up (last night)"

1. **Ticket 1, the help desk:** "alice can't get on the network at her desk. Her password is right:
   we reset it twice. It started when the RADIUS server was rebuilt."
2. **Ticket 2, security:** "The authorized penetration test (pentest) scans srv1 from pc1. The
   pentester says it ran; the IDS raised nothing." The scan is the **Test your defense: the pentest SYN scan of srv1**
   test: synchronize (SYN) packets to common ports.
3. **Ticket 3, the users:** "srv1's web site doesn't load from the staff Local Area Network (LAN)
   since last night. Ping to srv1 fails too."

Work Ticket 1 first: until pc1 is on the network, the other two can't be reproduced from it.

| Node | Role | Interface | Address |
|---|---|---|---|
| `pc1` | staff laptop, 802.1X supplicant as `alice`, Media Access Control (MAC) address `02:00:00:00:00:10` | eth1 | `192.168.10.10/24` |
| `sw1` | access switch, 802.1X authenticator (hostapd) on eth2; eth1 uplink to fw, mirrored to eth3; eth4 radius | br0 | `192.168.10.2/24` |
| `radius` | FreeRADIUS, users `alice` and `bob` | eth1 | `192.168.10.5/24` |
| `ids` | Suricata on the mirror (no address on its sensor port) | eth1 | none |
| `fw` | zone firewall (nftables on FRRouting (FRR)) | eth1, eth2 | `192.168.10.1/24`, `192.168.20.1/24` |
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

Every control in this office is a chain of devices, and each device in the chain keeps its own
evidence. Don't guess at the end of the chain. Read each device's evidence in order, and find the
**first device that didn't do what the next one expected**. That is the fastest way to a cause.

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

### Where a chain can break

Each chain can break in many places, and several breaks give the same symptom. The table lists real
breaks from this module's earlier labs and from the standards. Use it to see how many causes one
symptom can have, and which evidence tells them apart. It is not a list of this office's faults.

| Chain | A break that happens in real networks | What the evidence shows |
|---|---|---|
| firewall | a drop rule sits above the accept rule that should match | nftables runs a chain's rules in order: the drop rule's counter rises, the accept rule's stays at zero |
| 802.1X | the supplicant doesn't trust the server's certificate (another certificate authority, another server name) | the login stops in the Transport Layer Security (TLS) phase, before any password is checked (`security-access-control-dot1x`) |
| detection | the rules file has an error, so a rule doesn't load | `suricata.log` counts the rules that failed to load at start and at each reload (`security-detection-rules`) |
| firewall | the server's route back to the client points somewhere else | fw counts the request leaving towards the server, but no reply ever enters fw from the server side |
| 802.1X | the account is disabled, or the password is wrong | the server logs a reject for that user name, and the switch counts a reject, not a missing answer (the lab on RADIUS policy shows the log line) |
| detection | the mirror copies only one direction, or another port | the `tc` filter's counter stays still, or the sensor sees requests and no replies (`security-detection-mirroring`) |
| 802.1X | the login succeeds, but nothing opens the port | the server logs `Login OK` and the supplicant is authorized, but no static entry appears on the port (`security-access-control-dot1x`, Task 1) |
| detection | a suppress entry in `threshold.config` silences the rule for that source | the flow and protocol events are written, the alert isn't (`security-detection-tuning`) |

### "Didn't see it" or "saw it and didn't match"

For a sensor, these are different faults with different fixes. If the packets never reached it,
the problem is the copy (mirror, cabling, a port that never forwarded them). If they reached it and
nothing matched, the problem is a rule. Prove which before editing anything: a capture on the sensor
port and Suricata's own flow events answer it in a minute.

### Which rule decides each packet

A connection is more than its first packet: every packet of it, in each direction, meets the
firewall's chains, with its own source, destination and interfaces. For each packet you care about,
work out which rule decides it, in order, as the firewall reads them, and compare that with the
counters before and after one try.

### One change at a time

Change one thing, test, and note what changed. If it didn't help, undo it before trying the next
idea: a second change on top of a wrong first one makes a new fault.

## Part 1 — Ticket 1: alice can't log in

```show
title: Where does a login stop?
text: Simulated. The chain an 802.1X login crosses, and the evidence at each hop.
simulate:
  - caption: pc1's supplicant sends EAP over LAN (EAPOL) Start. sw1 hears it on eth2 and asks for an identity, with the Extensible Authentication Protocol (EAP).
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

Start at pc1. Run **pc1: supplicant status**, **sw1: 802.1X sessions and pc1's port** and **radius:
last log lines** in **Tests**. Then read each device's log in full.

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

Start a capture on ids's sensor port, then run the pentest test. Look at what Suricata wrote about
pc1's flows (`jq` on `eve.json`, filtered on `src_ip`). Then read rule 1000002, option by option,
against the scan's packets.

**Predict.** If ids received the scan's packets, which of Suricata's files proves it without any
rule? And if it didn't, where would you look next?

**Task 2.** Make the pentest scan raise the scan alert on ids, without changing what the scan does.

## Part 3 — Ticket 3: the web site times out

```show
title: Every packet meets the chain
text: Simulated. The packets of one connection through fw, in both directions.
simulate:
  - caption: pc1's first packet to srv1 port 80 enters fw on eth1 and leaves on eth2. Some rule in the forward chain decides it.
    send:
      - {path: [pc1, sw1, fw, srv1], label: "pc1 → srv1", color: "#e8590c"}
  - caption: Every later packet of the same connection, in either direction, meets the chain again. Which rule decides each one? The counters, read before and after one try, tell you.
    send:
      - {path: [srv1, fw], label: "srv1 → pc1: which rule?", color: "#c2255c"}
      - {path: [pc1, sw1, fw], label: "pc1 → srv1: which rule?", color: "#e8590c", at: 0.5}
```

Watch fw while pc1 tries. Run **fw: ruleset with counters** before and after one **pc1 browses
srv1**, and watch the drop log (`timeout 20 tcpdump -lni nflog:1` on fw).

**Predict.** Before you read the counters, write down which of fw's rules you expect each packet of
one page load to meet, in each direction. What should the counters and the drop log show if every
packet is accepted, and how would each differ if one packet were dropped?

**Task 3.** Make srv1's web site, and ping, work from the staff LAN again, without opening srv1 to
anything else from the staff LAN.

## Summary

- Every control here is a chain of devices, and each device keeps its own evidence.
- Read the evidence in order and find the first device that didn't do what the next one expected.
- Several different breaks can give the same symptom, so let the evidence choose between them.
- For a sensor, "didn't see it" and "saw it and didn't match" are different faults. Prove which one
  you have before you edit anything.
- Change one thing, test, and undo it if it didn't help.
- A ticket isn't closed by switching a control off. The port stays locked, the rules stay and the
  default deny stays.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Chain | the devices a login, a detection or a connection passes through, in order | Follow the path, device by device |
| Evidence | what one device records about its own part: a log, a counter, a status or a capture | Follow the path, device by device |
| Symptom | what the user sees, often far from the device that decided | Follow the path, device by device |
| Mirror | the copy of the switch's uplink that feeds the sensor | "Didn't see it" or "saw it and didn't match" |
| Sensor | the port and program that read that copy | "Didn't see it" or "saw it and didn't match" |
| Default deny | a policy that drops whatever no rule accepts | Scenario |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-troubleshooting
```

## Further consideration

1. A change to a security control can look right and still be wrong. What check, run before or right
   after the change, would catch that?
2. Which logs from this office would you ship to a central collector first, so that you could see a
   problem at every desk at once?
3. A detection that has stopped working looks the same as a quiet network. How would you notice the
   difference?

## Reference

- [hostapd.conf](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): the authenticator's settings
- [FreeRADIUS: radiusd(8)](https://freeradius.org/radiusd/man/radiusd.html): running and debugging the server
- [Suricata user guide: rules](https://docs.suricata.io/en/latest/rules/index.html): the rule format and every keyword, for reading a rule as Suricata does
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): how nftables rules match packets, and the criteria they can use
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): chains, rule order and counters
