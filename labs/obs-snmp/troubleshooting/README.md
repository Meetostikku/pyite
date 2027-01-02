# SNMP troubleshooting

## Introduction

**Recap.** `snmp-primer` told the story of the Simple Network Management Protocol (SNMP), and the five `snmp-scale-*` labs built a working setup on two routers: polling with GetBulk, rates that survive wraps and restarts, SNMPv3 users and views, notifications, and the routing daemons' own data through AgentX.

**The problem.** A monitoring setup is a chain: a poller, a network, an agent, a receiver for notifications. When one link breaks, the person who notices sees a symptom, a gap in a graph or a message in a terminal, and rarely the cause. SNMP's own architecture divides an engine into separate subsystems, each with its own job (Request for Comments (RFC) 3411), and each one fails in its own way. This lab practices telling them apart, one ticket at a time.

**Where this lab fits.** This is the last lab of the SNMP module, the first module of the Observability area. It uses the series' network and everything `snmp-scale-poll` to `snmp-scale-agentx` taught. After it, the area goes on to Prometheus and alerts in `auto-observability-primer`.

## Before you start

- `snmp-scale-poll`, `snmp-scale-wrap`: GetBulk, ifIndex, counters, rates and the poller `poll-rate`.
- `snmp-scale-v3`, `snmp-scale-traps`, `snmp-scale-agentx`: SNMPv3 users and views, engine IDs, notifications and AgentX.

## Scenario

The SNMP setup from the series has run for a month. Last week the team made three changes, each one small and each one reviewed: the poller moved to 64-bit counters, `r2`'s SNMP agent settings were brought in line with the naming plan, and `r1`'s notifications moved to SNMPv3. Now three tickets are waiting. Each comes from someone who saw a symptom, not a cause. Find the cause by asking each part what it saw, fix it with the smallest change, and confirm the fix the way the person who filed the ticket would.

| Node | Role | Address |
|---|---|---|
| `nms` | management station: net-snmp tools, `poll-rate`, `snmptrapd` writing to `/var/log/snmptraps.log` | `eth1` 192.168.2.10/24 |
| `r1` | FRRouting (FRR) router with `snmpd` as AgentX master; polled at 192.168.2.1 | loopback 10.255.0.1 |
| `r2` | FRR router with `snmpd` as AgentX master; polled at its loopback | loopback 10.255.0.2 |
| `pc1` | sends a steady 8 Mbit/s to `nms` through `r1` eth1 | `eth1` 192.168.1.10/24 |

The test secrets: the community `lab-ro`, the SNMPv3 user `mon` (`SHA-256` `mon-auth-pass`, `AES` `mon-priv-pass`) on both routers, and the SNMPv3 user `traps` (`trap-auth-pass`, `trap-priv-pass`). On the routers, `snmpd-ctl stop|start|restart` manages the agent; its configuration is `/etc/snmp/snmpd.conf`, and its persistent file, with the users, `/var/lib/net-snmp/snmpd.conf`. On `nms`, `trapd-ctl stop|start|restart` manages `snmptrapd`, configured in `/etc/snmp/snmptrapd.conf`; each log line says how a notification came (version, and community or user).

> **What's real here.** net-snmp's agent, tools and receiver, and FRR, are the real programs. `poll-rate` is a small shell script; read it with `cat /usr/local/bin/poll-rate`.

## Concepts for this lab

### A method for an SNMP problem

Request for Comments (RFC) 3411 divides an SNMP engine into a dispatcher that sends and receives over a transport such as the User Datagram Protocol (UDP), a message processing subsystem, a security subsystem such as the User-based Security Model (USM), and an access control subsystem such as the View-based Access Control Model (VACM), with applications such as the command responder and the notification receiver on top. A message meets them roughly in that order. Each has its own job and its own failures, so reading the exact symptom usually tells you which stage stopped the request.

Some failures get an explicit error and others get silence. For SNMPv1, [RFC 1157 §4.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-4.1) says an entity that fails authentication discards the datagram, and RFC 3584 §5.2.1 treats an unknown SNMPv2c community the same way, so you see only a timeout; the RFCs don't say why.

For SNMPv3, RFC 3414 §3.2 gives a distinct counter to each USM failure, such as an unknown user name, a wrong digest or an unsupported security level, which is what lets a client name the problem.

When the end looks wrong, walk the stages from the start:

1. **Reproduce the symptom** exactly as the person saw it: the same command, the same user, the same router.
2. **Read the error word for word.** SNMP's errors are precise, and each points at one layer: the transport, the version, USM, VACM, or the receiver.
3. **Split the path in two:** does a simpler request work (a v2c `get` of `sysUpTime.0`, another user, another router)? Then the fault is in what differs.
4. **Look on the wire**, with a capture on the link: did the request leave, did an answer come back, what did it say?
5. **Fix it, then prove it** with the real request, or a real event for a notification.

### What each answer means

Use this map to match the exact message on your screen — or the absence of one — to the layer that rejected the packet and the configuration to inspect first:

| What you see | Which layer said no | What to look at |
|---|---|---|
| `Timeout: No Response` | nothing answered: address, port, agent not running, or a community or user it silently ignores | the agent's `agentAddress`, `rocommunity`, a capture |
| `Unknown user name` | USM: the agent found no user that matches the request | the agent's users, as it stores them, and its settings |
| `Authentication failure` | USM: the user exists, the key doesn't match | the password, the protocol |
| `authorizationError` | VACM: the level is below what the group requires | the group's `access` line |
| `No Such Object` | VACM's view, or no one serves that object | the view, AgentX registrations |
| `There is no such variable name in this MIB` | an SNMPv1 error (noSuchName) | the request: its version and the objects it asks for |
| A notification shows up in a capture but not in the log | the receiver dropped it | `snmptrapd.conf`, against what the notification carries |

## Part 1 — Ticket 1: the poller went quiet

> **Ticket.** "Since we switched `poll-rate` to the 64-bit counter on Tuesday, it prints nothing useful for r1 eth1. Before, it worked. r1 is fine, and traffic is flowing. — capacity planning"

### Where to look

Reproduce it, then read what the script asks for, and ask the same thing by hand:

```bash on:nms
poll-rate 192.168.2.1 eth1 5 1
grep -nE '^(V|OID)=|snmp(get|walk)' /usr/local/bin/poll-rate
```

```show
title: "Live: the poller's requests to r1"
text: "Live: SNMP on the r1–nms link while poll-rate runs. Decode each request and its response, and compare them with a request that works."
live:
  link: r1:eth2
  filter: SNMP
```

Then send r1 the same request in two ways, and compare the answers:

```bash on:nms
snmpget -v1 -c lab-ro 192.168.2.1 sysUpTime.0
snmpget -v2c -c lab-ro 192.168.2.1 sysUpTime.0
```

Add the 64-bit counter of eth1 (its ifIndex is in `snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName`) to each and compare.

**Predict.** If the community were wrong, would the answer look like this?

**Task 1.** Make `poll-rate 192.168.2.1 eth1 5 1` print eth1's rate again, keeping the 64-bit counter.

**What the check confirms.** On `nms`, `poll-rate 192.168.2.1 eth1 5 1` prints a rate between 6 and 11 Mbit/s.

## Part 2 — Ticket 2: r2 says it doesn't know us

> **Ticket.** "Our monitoring user `mon` reads r1 fine, but every request to r2 fails with 'Unknown user name'. Nobody touched the users on r2: the change last week was only the naming plan. — network operations"

### Where to look

Reproduce it for both routers, then read r2's agent configuration and the users it has stored, and compare them with r1's:

```bash on:nms
M="-v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass"
snmpget $M 192.168.2.1 sysUpTime.0
snmpget $M 10.255.0.2 sysUpTime.0
```

```bash on:r2
grep -vE '^(#|$)' /etc/snmp/snmpd.conf
grep '^usmUser' /var/lib/net-snmp/snmpd.conf
```

```show
title: "Live: mon's request to r2"
text: "Live: SNMP on the r1–r2 link, where nms's requests to r2's loopback travel. Decode each request and what r2 sends back, field by field."
live:
  link: r1:eth3
  filter: SNMP
```

**Predict.** The ticket says nobody touched the users on r2. If that's true, what else could make a user that is stored on the router stop matching a request?

**Task 2.** Make `mon` read `r2` again, with authPriv as before.

**What the check confirms.** On `nms`, `mon` at authPriv reads `ifName.1` on 10.255.0.2.

## Part 3 — Ticket 3: r1's traps vanished

> **Ticket.** "Since r1's notifications moved to SNMPv3, nms hasn't logged a single link trap from it, though we pulled a cable on purpose to test. The capture shows the traps arriving. — network operations"

### Where to look

Make an event, watch for it on the wire, and look at what the receiver logged and how it's set up:

```bash on:r1
ip link set eth3 down; sleep 12; ip link set eth3 up
grep -n '^trapsess' /etc/snmp/snmpd.conf
```

```show
title: "Live: r1's notifications to nms"
text: "Live: SNMP on the r1–nms link during the flap. Decode each trap's header, and compare it with what the receiver is set up to accept."
live:
  link: r1:eth2
  filter: SNMP
```

```bash on:nms
tail -n 5 /var/log/snmptraps.log
cat /etc/snmp/snmptrapd.conf
```

**Predict.** The receiver logged r1's traps before the move to SNMPv3. What does `snmptrapd` need, before it can accept an SNMPv3 notification, that it didn't need for a v2c one?

**Task 3.** Make `nms` log `r1`'s SNMPv3 link traps. Test it with a flap of eth3 on `r1`.

**What the check confirms.** On `nms`, the log has a `linkDown` from `r1`.

## Summary

- A message meets the transport, message processing, security, access control and the application in roughly that order, and each stage fails in its own way.
- SNMP's errors are precise: the exact words usually tell you which layer stopped the request, so read them word for word and keep them in the ticket.
- Silence is a symptom too: some refusals send an error back, and others show up only as a timeout.
- When a simpler request works, the fault is in what differs between the two requests.
- A capture on the link shows whether the request left, whether an answer came back and what it said.
- A fix is proven by the real request, or a real event for a notification.
- Fix the layer that's wrong with the smallest change; turning security off closes the ticket and opens the network.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SNMP engine | The part of an SNMP program that sends, receives, secures and controls access to messages | A method for an SNMP problem |
| Dispatcher | The part of the engine that sends and receives over a transport | A method for an SNMP problem |
| User-based Security Model (USM) | The security subsystem that checks a message's user and key | A method for an SNMP problem |
| View-based Access Control Model (VACM) | The access control subsystem, with its groups, levels and views | A method for an SNMP problem |
| Application | What sits on top of the engine, such as the command responder or the notification receiver | A method for an SNMP problem |
| Splitting the path | Trying a simpler request to see which part of the original one fails | A method for an SNMP problem |
| Timeout | No answer at all, which doesn't say why | What each answer means |

## Verify

```console
labctl check snmp-troubleshooting
```

## Security lens

- Every fix here could have been "turn security off": `-v2c` with a community everywhere, `disableAuthorization yes` on the receiver. They'd close the tickets and open the network. Fix the layer that's wrong instead.
- A change to an SNMP agent's settings that looks cosmetic can break every user on the device and every receiver of its notifications. Treat it like a security change, with a plan for both ends.
- Error messages are evidence: `Unknown user name` and `authorizationError` are different problems in different layers. Keep the exact text in the ticket.

## Further consideration

1. Which of these three faults would a check after the change have caught, and what would that check be?
2. Your network has 400 routers. How would you find every router where Ticket 2's problem is waiting, before anyone files a ticket, without logging in to each?

## Reference

- [RFC 3411](https://www.rfc-editor.org/rfc/rfc3411.html): SNMP's engine architecture: dispatcher and transport, message processing, security and access control subsystems, and applications (Introduction, Concepts)
- [RFC 1157 §4.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-4.1): an entity discards a datagram that fails authentication (Concepts)
- [RFC 3414 §3.2](https://www.rfc-editor.org/rfc/rfc3414.html#section-3.2): the USM counters for unknown user, wrong digest and unsupported security level (Concepts)
- [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416.html) and [RFC 3584](https://www.rfc-editor.org/rfc/rfc3584.html): the protocol operations and errors, and how SNMPv1 and later versions coexist (Concepts)
- [RFC 3414](https://www.rfc-editor.org/rfc/rfc3414.html) and [RFC 3415](https://www.rfc-editor.org/rfc/rfc3415.html): USM and VACM, and their errors (Concepts)
- [net-snmp snmpd.conf(5)](http://www.net-snmp.org/docs/man/snmpd.conf.html) and [snmptrapd.conf(5)](http://www.net-snmp.org/docs/man/snmptrapd.conf.html): the agent's and the receiver's settings (Concepts)
