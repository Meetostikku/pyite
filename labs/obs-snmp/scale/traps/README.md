# Traps and informs: the agent speaks first

## Introduction

**Recap.** `snmp-primer` told the story of the Simple Network Management Protocol (SNMP), and the first three labs of this series polled two routers and locked their agents down with SNMPv3 users (`snmp-scale-poll`, `snmp-scale-wrap`, `snmp-scale-v3`). Every one of those exchanges began with the manager asking.

**The problem.** A poller only learns what was true at the moment it asked. A link that fails and comes back between two polls leaves no trace, and one that fails right after a poll is not seen until the next. What closes that gap is a message the device sends by itself as soon as something changes: an SNMP **notification**. The open question is whether it arrives, because the network it reports on may be the one that is failing.

**Where traps and informs came from.** Traps go back to before SNMP: its 1987 predecessor, the Simple Gateway Monitoring Protocol (SGMP), already had a Trap Request message type ([Request for Comments (RFC) 1028 §3.3](https://www.rfc-editor.org/rfc/rfc1028.html)). The inform is one of SNMPv2's additions over SNMPv1 ([RFC 3410 §4](https://www.rfc-editor.org/rfc/rfc3410.html#section-4)). RFC 1448, the protocol operations of party-based SNMPv2 by J. Case, K. McCloghrie, M. Rose and S. Waldbusser (April 1993), defined it as a message from one entity acting in a manager role to another ([RFC 1448 §4.2.7](https://www.rfc-editor.org/rfc/rfc1448.html)). RFC 3416 §4.2.7 has it sent on behalf of a notification originator, the role r1's agent plays here.

**Where this lab fits.** This is lab 4 of the five-lab series `snmp-scale`, in the SNMP module. It makes `r1` report its own link changes to `nms`, first as traps, then as informs, then with SNMPv3. The next lab, `snmp-scale-agentx`, adds the routing daemons' own notifications.

## Before you start

- `snmp-scale-v3` (lab 3 of this series): what an engine ID, an authoritative engine and a localized key are. This lab uses `r1`'s fixed engine ID and the SNMPv3 users and views you made there.
- `services-logging-snmp-frr` sent a first trap by hand with `snmptrap`. Here the agent sends them by itself.

## Scenario

Polling every five minutes means a link can fail and come back between two polls, and nobody knows. The operations team wants `r1` to report link changes itself, the moment it sees them, to the management station `nms`. You'll make `r1` send a notification when a link goes down or up, see why a trap can be lost and an inform can't (quite), hand each notification to a small program, and finally send them with SNMPv3, so they can't be read or faked.

The nodes and addresses are those of the series: `r1` (192.168.2.1 on the operations local area network (LAN)) sends to `nms` (192.168.2.10), where `snmptrapd` listens on User Datagram Protocol (UDP) port 162 and writes every notification it accepts to `/var/log/snmptraps.log`, one line each. `trapd-ctl stop|start|restart` on `nms` manages it. The test secrets in this lab: the community `lab-trap`, and an SNMPv3 user `traps` with the passwords `trap-auth-pass` and `trap-priv-pass`.

## Concepts for this lab

### Notifications: traps and informs

A poll only sees the state at the moment it runs, so a link that fails and recovers between two polls leaves no trace. A **notification** flips the direction: the agent speaks first, without being asked (Request for Comments (RFC) 3416 §4.2.6, §4.2.7). There are two kinds, which differ in whether the receiver confirms:

| Kind | Protocol Data Unit (PDU) | Answered? | If it's lost |
|---|---|---|---|
| Trap | `SNMPv2-Trap` (type 7) | no | gone; the sender never knows |
| Inform | `InformRequest` (type 6) | yes, with a `Response` (type 2) | the sender sends it again, up to its retry count |

[RFC 3416 §4.2.6](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.6) says there is no confirmation associated with a trap; §4.2.7 calls an inform a confirmed delivery mechanism, although there is no guarantee of delivery. The effect is that a lost trap is silent, while an inform whose response is lost can be sent again and arrive twice (as Part 2 shows).

Every SNMP version 2 notification starts with two variables: `sysUpTime.0`, when it happened by the agent's clock, and `snmpTrapOID.0`, which notification it is.

Then come the variables that notification carries. SNMPv1 used a separate Trap-PDU with its own header fields ([RFC 1157 §4.1.6](https://www.rfc-editor.org/rfc/rfc1157.html#section-4.1.6)); the SNMPv2 notification PDUs carry everything in the variable bindings instead (RFC 3416 §4.2.6). `linkDown` (Interfaces Management Information Base (IF-MIB), RFC 2863) carries `ifIndex`, `ifAdminStatus` and `ifOperStatus` of the interface that changed.

Notifications go to UDP port 162 on the receiver, a **notification receiver** in [RFC 3413](https://www.rfc-editor.org/rfc/rfc3413.html)'s words, here `snmptrapd`.

### How an agent notices: events from its own polls

Something has to see the change. On a router the interface driver tells the system, and its SNMP agent sends `linkDown` straight away. net-snmp's agent on Linux instead **polls its own MIB**: the Distributed Management Event MIB (DISMAN-EVENT-MIB, [RFC 2981](https://www.rfc-editor.org/rfc/rfc2981.html)) lets it check a value on a schedule and send a notification when a test becomes true.

RFC 2981 describes it as monitoring MIB objects and taking simple action when a trigger condition is met, and its mteTriggerFrequency sets the seconds to wait between samples. The effect is that a change shorter than the sampling interval can go unseen. Four directives wire that loop together in `snmpd.conf` (snmpd.conf(5)):

| Directive | Does |
|---|---|
| `monitor -r 5 -e linkDownTrap "link down" ifOperStatus == 2` | every 5 s, test each `ifOperStatus`; when one becomes `down(2)`, fire the event `linkDownTrap` |
| `notificationEvent linkDownTrap linkDown ifIndex ifAdminStatus ifOperStatus` | the event sends `linkDown` with those three objects |
| `iquerySecName internalUser` and `rouser internalUser` | the user the agent queries itself as, and its right to read |
| `trap2sink`, `informsink`, `trapsess` | where notifications go, and how |

The test fires only on a change, when it goes from false to true, so a link that stays down sends one `linkDown`, not one every 5 seconds. net-snmp also has a one-line `linkUpDownNotifications yes`, but it tests every 60 seconds; a link that is down for 30 seconds can come and go unseen. That's why this lab writes the monitors out with `-r 5`.

<details class="deeper"><summary>Going deeper: where the Event MIB came from</summary>

The Event MIB's module, DISMAN-EVENT-MIB, names the Internet Engineering Task Force (IETF) Distributed Management Working Group as its organization. RFC 2981, of October 2000, was edited by R. Kavasseri, with B. Stewart as the author of the previous version ([RFC 2981](https://www.rfc-editor.org/rfc/rfc2981.html)).

</details>

### The receiver decides what to accept

`snmptrapd` drops every notification it hasn't been told to accept (snmptrapd.conf(5)). Each rule names a community or SNMPv3 user and what to do with it: `log` (write it down), `execute` (run a handler program) and `net` (forward it). `authCommunity log lab-trap` on `nms` accepts `lab-trap` for logging only.

### SNMPv3 notifications turn discovery around

For a request, the agent is the authoritative engine and the manager discovers it (lab 3). The rule flips for traps because [RFC 3414 §1.5.1](https://www.rfc-editor.org/rfc/rfc3414.html#section-1.5.1) ties authority to whether the message expects a response: the receiver is authoritative for a confirmed message, and the sender for an unconfirmed one such as a **trap**. So the sender signs with its own engine ID, boots and time, and no one asks first. The effect is that the receiver must already know the sender's engine ID, and hold the user's keys localized to it (`createUser -e ENGINEID …` in `snmptrapd.conf`, RFC 3414 §3.1.1, snmptrapd.conf(5)).

An **inform** is a confirmed message that expects a response, so it works like a request in reverse: the receiver is authoritative, and the sender discovers the receiver's engine ID. The effect is that the receiver's keys are localized to its own engine ID alone, so it needs no per-sender engine ID.

## Part 1 — Link traps from r1

### The idea

Make `r1` watch its interfaces every 5 seconds and send a trap to `nms` when one changes.

**Task 1.** On `r1`, add the self-query user, the two events, the two monitors and the trap destination, and restart the agent:

```bash on:r1
cat >> /etc/snmp/snmpd.conf <<'CONF'
iquerySecName   internalUser
rouser          internalUser
notificationEvent  linkDownTrap  linkDown ifIndex ifAdminStatus ifOperStatus
notificationEvent  linkUpTrap    linkUp   ifIndex ifAdminStatus ifOperStatus
monitor  -r 5 -e linkUpTrap   "link up"   ifOperStatus != 2
monitor  -r 5 -e linkDownTrap "link down" ifOperStatus == 2
trap2sink       192.168.2.10 lab-trap
CONF
snmpd-ctl restart
```

- `trap2sink 192.168.2.10 lab-trap`: send SNMPv2 traps there, with the community `lab-trap`.
- `ifOperStatus != 2` for `linkUp`: up is 1, but an interface can also be `testing(3)` or `dormant(5)`; anything not down counts.

Then take `r1`'s link to `r2` down for 15 seconds, and read the log on `nms`:

```bash on:r1
ip link set eth3 down; sleep 15; ip link set eth3 up
```

```bash on:nms
tail -n 4 /var/log/snmptraps.log
```

```show
title: A link trap, sent once, never answered
text: "Watch r1–nms with the SNMP preset during the flap: two traps, one on the way down and one on the way up, and nothing back."
live:
  link: r1:eth2
  filter: SNMP
simulate:
  - caption: "eth3 goes down. At the monitor's next check, at most 5 seconds later, ifOperStatus is 2, and linkDownTrap fires."
    links: {r1:eth3: down}
  - caption: "r1 sends nms one SNMPv2 trap with the community lab-trap: one UDP packet, and nothing comes back."
    send: [{from: r1, to: nms, label: linkDown trap, color: "#c92a2a"}]
  - caption: "15 seconds later eth3 comes up, and the next check sends linkUp, again with no answer."
    links: {r1:eth3: up}
    send: [{from: r1, to: nms, label: linkUp trap, color: "#2b8a3e"}]
  - caption: "A trap is sent once. If that one packet were lost, nms would never know; Part 2's informs ask for a receipt."
```

### What happened

Two entries, a few seconds after each change: `snmpTrapOID.0 = OID: IF-MIB::linkDown` with `ifIndex` of eth3, `ifAdminStatus down(2)` and `ifOperStatus down(2)`, then `IF-MIB::linkUp`. Each took up to 5 seconds to come, the monitor's interval. In the capture, each trap is one UDP datagram to port 162, and nothing comes back: `r1` has no way to know whether `nms` got it.

You may see more: when eth3 drops, Open Shortest Path First (OSPF) and the Border Gateway Protocol (BGP) on `r1` lose their neighbor, but nothing reports that yet; lab 5 makes the routing daemons send their own traps.

```quiz
question: "The link is down for 3 seconds, between two of the monitor's 5-second checks. What does nms get?"
choices:
  - text: "Possibly nothing: the monitor only sees the state at each check"
    correct: true
    why: "A test that polls can miss a change shorter than its interval; that's why 60 s is too long."
  - text: "A linkDown and a linkUp, always"
    why: "Only if a check falls inside the 3 seconds."
  - text: "A linkDown, repeated every 5 seconds"
    why: "The event fires on a change of the test, not every time it's true."
```

## Part 2 — Informs: asking for a receipt

### The idea

A trap lost on the way is lost for good. An inform asks the receiver to answer, and the sender retries until it does, or gives up. Here is a recording of `r1` sending informs to `nms` while a filter on `nms` threw away every answer after the first.

```show
title: An inform is sent again until it's answered
text: "Informs and their answers on r1–nms, from a capture of this lab: one answered at once, one whose answers were dropped."
simplifies: "Six of the second inform's sends shown as they happened; the filter that dropped the answers isn't part of the lab."
scene:
  type: ladder
  parties: [{r1: "r1 (sender)"}, {nms: "nms (snmptrapd)"}]
  from: "snmp-scale-traps, informsink on r1, tshark on nms eth1, second inform's answers dropped with tc"
simulate:
  - caption: "eth3 goes down. r1 sends an InformRequest, request-id 1991641722, carrying linkDown."
    send:
      - {from: r1, to: nms, label: "InformRequest linkDown", pdu: {proto: SNMPv2c InformRequest, request-id: "1991641722", trap: "IF-MIB::linkDown"}}
  - caption: "0.6 ms later nms answers with a Response, same request-id: r1 knows it arrived."
    send:
      - {from: nms, to: r1, label: "Response", color: "#2b8a3e", pdu: {proto: SNMPv2c Response, request-id: "1991641722"}}
  - caption: "eth3 comes back up 5.5 s later: a new inform, request-id 1991641732. Its answer is dropped on the way."
    send:
      - {from: r1, to: nms, label: "InformRequest linkUp", pdu: {proto: SNMPv2c InformRequest, request-id: "1991641732", trap: "IF-MIB::linkUp"}}
  - caption: "No answer in 1 s: r1 sends the same inform again, same request-id, and again every second."
    send:
      - {from: r1, to: nms, label: "retry 1 (6.47 s)", pdu: {proto: SNMPv2c InformRequest, request-id: "1991641732"}}
      - {from: r1, to: nms, label: "retry 2 (7.47 s)", pdu: {proto: SNMPv2c InformRequest, request-id: "1991641732"}}
  - caption: "Five retries in all, the last at 10.47 s. Then r1 gives up. nms logged the inform every time it arrived; the sender just never heard back."
    send:
      - {from: r1, to: nms, label: "retries 3–5 (8.47–10.47 s)", color: "#c92a2a", pdu: {proto: SNMPv2c InformRequest, request-id: "1991641732"}}
```

**Task 2.** On `r1`, send informs instead of traps:

```bash on:r1
sed -i 's/^trap2sink       192.168.2.10 lab-trap$/informsink      192.168.2.10 lab-trap/' /etc/snmp/snmpd.conf
snmpd-ctl restart
ip link set eth3 down; sleep 10; ip link set eth3 up
```

### What happened

`nms` logs the same `linkDown` and `linkUp` as before. In a capture you'd now see each one answered. The recording above shows what an inform buys and what it costs: the sender keeps the notification in memory and resends it (by default net-snmp tries 5 more times, 1 second apart), and the receiver may log one event several times. An inform makes a loss visible to the sender; it doesn't make the network reliable.

```quiz
question: "Why did nms log the linkUp inform six times in the recording?"
choices:
  - text: "Each retry arrived; only the answers were lost, so r1 kept sending"
    correct: true
    why: "The same request-id each time; a receiver can use it to spot duplicates."
  - text: "eth3 went up and down six times"
    why: "It went up once; the request-id didn't change."
  - text: "Informs are always sent six times"
    why: "Only until one is answered: the first inform was sent once."
```

## Part 3 — A handler for every notification

### The idea

A log file is for people. An alerting system wants each notification as a record it can parse. `snmptrapd` can run a program for each one (`traphandle`) and hand it the notification on standard input: the sender's host name, its address, then one line per variable.

**Task 3.** On `nms`, write a handler that appends one JavaScript Object Notation (JSON) line per notification to `/var/log/trap-events.jsonl`, allow `execute` for `lab-trap`, and restart `snmptrapd` with `trapd-ctl`, the lab's service command for it:

```bash on:nms
cat > /usr/local/bin/trap-to-json <<'SH'
#!/bin/sh
read host; read addr; trap=""
while read oid val; do
  case "$oid" in *snmpTrapOID.0) trap=$val ;; esac
done
from=$(echo "$addr" | sed -n 's/^UDP: \[\([0-9.]*\)\].*/\1/p')
printf '{"time":"%s","from":"%s","trap":"%s"}\n' "$(date -u +%FT%TZ)" "$from" "$trap" >> /var/log/trap-events.jsonl
SH
chmod 755 /usr/local/bin/trap-to-json
cat > /etc/snmp/snmptrapd.conf <<'CONF'
authCommunity log,execute lab-trap
traphandle default /usr/local/bin/trap-to-json
CONF
trapd-ctl restart
```

- `authCommunity log,execute lab-trap`: notifications with `lab-trap` may now be logged and handed to handlers. With `log` only, the handler is never run.
- `traphandle default`: run the program for every notification, whatever its `snmpTrapOID`.
- `read host; read addr`: the first two lines snmptrapd sends; the rest are `OID value` pairs.

Flap eth3 on `r1` again, then read the file on `nms`:

```bash on:nms
cat /var/log/trap-events.jsonl
```

```show
title: From a notification to a record
text: "What snmptrapd hands the handler for one linkDown from this lab, and the record the handler writes."
simplifies: "The variables after snmpTrapOID are left out of the record; a real handler would keep them."
scene: {type: terminal, host: "nms", prompt: "#", from: "snmp-scale-traps, trap-to-json on nms, net-snmp 5.9.4"}
simulate:
  - caption: "This is what snmptrapd writes to the handler's standard input (copied to a file by a version of the handler that keeps it): the host name, here from /etc/hosts, the address, then one variable per line."
    run:
      cmd: cat /tmp/handler-input.txt
      hl: {"UDP: [192.168.2.1]": info, "IF-MIB::linkDown": ok}
      out: |
        r1-eth2
        UDP: [192.168.2.1]:42342->[192.168.2.10]:162
        DISMAN-EVENT-MIB::sysUpTimeInstance 0:0:00:10.01
        SNMPv2-MIB::snmpTrapOID.0 IF-MIB::linkDown
        IF-MIB::ifIndex.13723 13723
        IF-MIB::ifAdminStatus.13723 down
        IF-MIB::ifOperStatus.13723 down
        SNMPv2-MIB::snmpTrapEnterprise.0 NET-SNMP-MIB::netSnmpAgentOIDs.10
  - caption: "The handler keeps the sender and the notification's name, and writes one line of JSON."
    run:
      cmd: tail -n 1 /var/log/trap-events.jsonl
      out: |
        {"time":"2026-12-23T21:36:52Z","from":"192.168.2.1","trap":"IF-MIB::linkDown"}
      hl: {"IF-MIB::linkDown": ok}
```

### What happened

One JSON line per notification, with the time, the sender and the notification's name, for example `IF-MIB::linkDown`. That is the shape every alert pipeline wants: a program can match on `"trap"` and decide who to page. Handlers run once per notification, so they must be quick; a slow one makes `snmptrapd` fall behind.

```quiz
question: "The handler is in place, but trap-events.jsonl stays empty while snmptraps.log fills. What's the likeliest cause?"
choices:
  - text: "authCommunity allows log but not execute for that community"
    correct: true
    why: "snmptrapd checks each action separately; log alone never runs a handler."
  - text: "r1 sends traps, and handlers only run for informs"
    why: "Handlers run for both."
  - text: "The handler must be in /etc/snmp"
    why: "traphandle takes any path."
```

## Part 4 — Notifications with SNMPv3

### The idea

`lab-trap` is a community: anyone on the operations LAN can read it, and send `nms` fake `linkDown`s with it. Send the notifications with an SNMPv3 user instead, signed and encrypted.

```show
title: For a trap, the sender is the authoritative engine
text: "Who must know what before an SNMPv3 trap is accepted, as in this lab."
simplifies: "Keys are named, not shown; the engine ID is r1's, set in its starting config."
scene:
  type: ladder
  parties: [{r1: "r1 (authoritative)"}, {nms: "nms (snmptrapd)"}]
  from: "snmp-scale-traps, trapsess on r1, snmptrapd on nms, net-snmp 5.9.4"
simulate:
  - caption: "r1 holds the user traps with keys localized to its own engine ID, 80:00:1F:88:04 followed by the text r1-agent."
    mark: {r1: {text: "keys for r1's engine", tone: info}}
  - caption: "It signs and encrypts the trap with those keys and its own boots and time, and sends it. Nobody is asked first: there is no discovery for a trap."
    send:
      - {from: r1, to: nms, label: "SNMPv3 trap, user traps", pdu: {proto: SNMPv3 SNMPv2-Trap, msgFlags: "03 (auth, priv)", Engine ID: "80001F880472312D6167656E74", User: traps, PDU: encryptedPDU}, new: [Engine ID]}
  - caption: "nms accepts it because its createUser -e named that same engine ID, so its keys for traps match r1's."
    mark: {nms: {text: "keys for r1's engine", tone: ok}}
  - caption: "Without -e, nms localizes the keys to its own engine ID. They don't match, and the trap is dropped without a line in the log."
    mark: {nms: {text: "no -e: wrong keys", tone: bad}}
    send:
      - {from: r1, to: nms, label: "SNMPv3 trap, user traps", drop: "keys for another engine", pdu: {proto: SNMPv3 SNMPv2-Trap, User: traps}}
```

**Task 4.** On `r1`, create the user `traps` and send authPriv traps with it, alongside the informs:

```bash on:r1
snmpd-ctl stop
echo 'createUser traps SHA-256 trap-auth-pass AES trap-priv-pass' >> /var/lib/net-snmp/snmpd.conf
echo 'trapsess -v3 -l authPriv -u traps -a SHA-256 -A trap-auth-pass -x AES -X trap-priv-pass 192.168.2.10:162' >> /etc/snmp/snmpd.conf
snmpd-ctl start
grep '^usmUser' /var/lib/net-snmp/snmpd.conf | grep -o '0x80[0-9A-Fa-f]*' | sort -u
```

On `nms`, add the user with `r1`'s engine ID, and accept it for logging and the handler:

```bash on:nms
cat >> /etc/snmp/snmptrapd.conf <<'CONF'
createUser -e 0x80001F880472312D6167656E74 traps SHA-256 trap-auth-pass AES trap-priv-pass
authUser log,execute traps
CONF
trapd-ctl restart
```

- `trapsess -v3 …`: one more notification destination, with the same options as `snmptrap`.
- `createUser -e 0x…`: `r1`'s engine ID, as the `grep` above printed it from its stored users: `80001F88` (net-snmp's enterprise number, 8072, with the top bit set), `04` (what follows is text), then `r1-agent` as American Standard Code for Information Interchange (ASCII) text (RFC 3411 §5).
- `authUser log,execute traps`: the SNMPv3 equivalent of `authCommunity`, at authentication or better.

Flap eth3 once more and read the log on `nms`.

### What happened

Every change now arrives twice: once as an SNMPv2c inform with `lab-trap`, once as an SNMPv3 trap from `traps`. Each log line says how it came: `INFORM, SNMP v2c, community lab-trap` for one, `TRAP2, SNMP v3, user traps` for the other. In a capture, the SNMPv3 one shows only the user name and an encrypted block. Once nothing needs the community, remove `informsink` and `authCommunity`, and the receiver accepts only signed notifications.

```quiz
question: "r1's engine ID changes. What happens to its SNMPv3 traps on nms?"
choices:
  - text: "They're dropped: nms holds traps's keys for the old engine ID"
    correct: true
    why: "The keys are localized to an engine ID on both ends; the receiver needs a new createUser -e."
  - text: "Nothing: nms discovers the new engine ID"
    why: "For traps no one discovers anything; the sender is authoritative."
  - text: "They arrive but can't be decrypted, and are logged as encrypted"
    why: "snmptrapd drops a notification it can't authenticate; it doesn't log it."
```

## Summary

- A notification lets the agent speak first, so a link that fails and recovers between two polls can still be reported.
- A trap is sent once and never answered, so a lost one is gone without a sign.
- An inform is answered, and the sender repeats it until an answer comes or its retries run out, so the receiver may log the same event several times.
- net-snmp's agent notices a change by testing its own values on a schedule, so a change shorter than the interval can go unseen, and a link that stays down is reported once.
- The receiver drops every notification it hasn't been told to accept, and permission to log and permission to run a handler are separate.
- For an SNMPv3 trap the sender is the authoritative engine and nobody is asked first, so the receiver must already hold the user's keys localized to the sender's engine ID; for an inform the receiver is authoritative.
- You made r1 report its link changes, first as traps, then as informs, and then as signed and encrypted SNMPv3 traps, and turned each one into a JSON record on the management station.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Notification | A message the agent sends without being asked | Notifications: traps and informs |
| Trap | A notification that is never answered | Notifications: traps and informs |
| Inform | A notification the receiver answers, and the sender repeats if no answer comes | Notifications: traps and informs |
| snmpTrapOID.0 | The variable that says which notification this is | Notifications: traps and informs |
| Notification receiver | The program that notifications are sent to, on UDP port 162 | Notifications: traps and informs |
| Event MIB | The standard way for an agent to check a value on a schedule and act when a test becomes true | How an agent notices: events from its own polls |
| Monitor | One such test in the agent's configuration, with its interval | How an agent notices: events from its own polls |
| Notification event | What a monitor fires: which notification to send, with which objects | How an agent notices: events from its own polls |
| Authoritative engine | The receiver for a confirmed message, the sender for a trap | SNMPv3 notifications turn discovery around |
| Handler | A program the receiver runs for each notification it accepts | Part 3 |

## Verify

```console
labctl check snmp-scale-traps
```

## Implementation notes

<details class="deeper"><summary>Going deeper: where traps come from on real routers</summary>

- On routers, link traps come from the interface's own event, not a poll; Cisco Internetwork Operating System (IOS) sends them per interface with `snmp trap link-status` and to a receiver set with `snmp-server host`. The receiver side is the same as here.
- On Nokia SR Linux (release 25.7), notifications go to a `trap-group` under `system snmp`: each destination has an address, a network instance and a security level, with SNMPv3 credentials in a `security-entry` like an access group's. The traps it can send are listed on the router in `/etc/opt/srlinux/snmp/installedTraps` once a trap group exists ([SR Linux 25.7: SNMP](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/snmp.html)).
- net-snmp's `defaultMonitors` and `linkUpDownNotifications` are shortcuts for `monitor` lines; this lab writes them out to use a 5-second interval.
- The `snmpTrapEnterprise.0` variable at the end of each notification from net-snmp names the agent that sent it (`netSnmpAgentOIDs.10`, Linux); it's there for receivers that translate SNMPv2 traps back into SNMPv1 (RFC 3584 §3.2).

</details>

## Security lens

- A community-based receiver accepts fake notifications from anyone who can reach UDP 162 and has sniffed the community. Fake `linkDown`s can page people at night; fake silence hides real outages. Prefer `authUser` with authentication.
- Handlers run with `snmptrapd`'s rights on every accepted notification. Never pass notification text to a shell unquoted; a variable's value is data from the network.
- Traps are also a sign of life: a router that should send notifications and has gone quiet is worth an alert of its own (a heartbeat, lab `obs-noc`).

## Further consideration

1. An inform is retried for a few seconds, then dropped. Is that better than a trap for a site whose link to the management station fails for minutes at a time? What would you add?
2. A flapping link sends a `linkDown` and `linkUp` every few seconds for an hour. What should the receiver do with them, and what should the sender?

## Reference

- [RFC 3416 §4.2.6, §4.2.7](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.6): InformRequest and SNMPv2-Trap PDUs (Concepts, Part 2)
- [RFC 3413 §3](https://www.rfc-editor.org/rfc/rfc3413.html#section-3): notification originators and receivers (Concepts)
- [RFC 2863 §6](https://www.rfc-editor.org/rfc/rfc2863.html#section-6): linkDown and linkUp and their objects (Concepts, Part 1)
- [RFC 2981](https://www.rfc-editor.org/rfc/rfc2981.html): the Event MIB, tests on a schedule that fire notifications (Concepts)
- [RFC 3414 §1.5.1, §3.1.1](https://www.rfc-editor.org/rfc/rfc3414.html#section-1.5.1): authoritative engine for confirmed versus unconfirmed PDUs (Concepts, Part 4)
- [RFC 1157 §4.1.6](https://www.rfc-editor.org/rfc/rfc1157.html#section-4.1.6): the SNMPv1 Trap-PDU (Concepts)
- [net-snmp snmpd.conf(5)](http://www.net-snmp.org/docs/man/snmpd.conf.html): `monitor`, `notificationEvent`, `iquerySecName`, `trap2sink`, `informsink`, `trapsess`, `linkUpDownNotifications` (Parts 1, 2, 4)
- [net-snmp snmptrapd.conf(5)](http://www.net-snmp.org/docs/man/snmptrapd.conf.html): `authCommunity`, `authUser`, `createUser -e`, `traphandle` (Parts 3, 4)
- [RFC 1028 §3.3](https://www.rfc-editor.org/rfc/rfc1028.html), November 1987: SGMP's Trap Request message type (Introduction)
- [RFC 1448 §4.2.7](https://www.rfc-editor.org/rfc/rfc1448.html), J. Case, K. McCloghrie, M. Rose and S. Waldbusser, April 1993: the InformRequest as party-based SNMPv2 defined it, from one manager-role entity to another (Introduction)
- [RFC 3410 §4–5](https://www.rfc-editor.org/rfc/rfc3410.html#section-4): the inform among SNMPv2's additions over SNMPv1 (§4), and RFCs 1441 to 1452 as party-based SNMPv2 (§5) (Introduction)
- [RFC 3416 §4.2.7](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.7): an inform sent on behalf of a notification originator (Introduction)
- [RFC 2981](https://www.rfc-editor.org/rfc/rfc2981.html), October 2000: its editor and previous author, and the IETF Distributed Management Working Group as the module's organization (Concepts)
- [RFC 1157 §2](https://www.rfc-editor.org/rfc/rfc1157.html#section-2): SGMP as SNMP's predecessor (Introduction)
- [RFC 3411 §5](https://www.rfc-editor.org/rfc/rfc3411.html#section-5): the snmpEngineID format, with its format octet and administratively assigned text (Part 4)
- [RFC 3584 §3.2](https://www.rfc-editor.org/rfc/rfc3584.html#section-3.2): translating SNMPv2 notifications to SNMPv1, where snmpTrapEnterprise.0 is used (Implementation notes)
