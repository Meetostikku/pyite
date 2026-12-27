# AgentX: the routing daemons answer for themselves

## Before you start

- `snmp-scale-traps`: this lab uses `r1`'s users, the view `monView`, and the notification setup that sends to `nms`.

## Scenario

`nms` can see every interface on both routers, but not the routing. When the link to `r2` failed in lab 4, `nms` got a `linkDown` and nothing else, though both routers had just lost their Open Shortest Path First (OSPF) neighbor and their Border Gateway Protocol (BGP) session. The agent on each router, `snmpd`, knows interfaces from the kernel. It knows nothing about OSPF or BGP: only the routing daemons do. You'll connect FRR's daemons to `snmpd` with the Agent Extensibility protocol (AgentX), read their Management Information Bases (MIBs) from `nms`, and get a BGP trap when a session goes down.

The nodes and addresses are those of the series: `nms` (192.168.2.10) polls `r1` at 192.168.2.1 and `r2` at 10.255.0.2. `r1` (AS65001) and `r2` (AS65002) are OSPF neighbors on 10.0.1.0/31 and eBGP peers across it.

## Concepts for this lab

### One agent, many owners of the data

A router's data lives in different programs: the kernel has the interfaces, `ospfd` has the OSPF neighbors, `bgpd` has the BGP peers. A manager wants to ask one agent, on port 161, for any of it. AgentX (Request for Comments (RFC) 2741) solves that:

- The **master agent** (`snmpd`, with `master agentx`) owns User Datagram Protocol (UDP) port 161, handles the manager and security (the User-based Security Model (USM) and the View-based Access Control Model (VACM)), and listens for subagents on a local socket, here `/var/agentx/master`.
- Each **subagent** (an FRR daemon, with `agentx` in its config) connects to that socket and **registers** the subtrees it serves: `bgpd` says "send me everything under BGP4-MIB".
- When a request arrives, the master checks the view, finds which subagent registered the object, asks it over AgentX, and sends the answer back to the manager.

Subagents also send notifications through the master, which adds them to its own and sends them to its sinks, with its own security. So the destinations and users you set up in lab 4 carry routing traps too.

### The routing MIBs FRR serves

FRR is built with its Simple Network Management Protocol (SNMP) modules in this lab's `frr-snmp` image (`-M snmp` on each daemon). These are the ones this lab reads:

| Daemon | MIB | Subtree | For example |
|---|---|---|---|
| `zebra` | Internet Protocol Forwarding Table MIB (IP-FORWARD-MIB), RFC 2096 | `.1.3.6.1.2.1.4.24` | the routing table, `ipCidrRouteTable` |
| `ospfd` | OSPF-MIB (RFC 4750) | `.1.3.6.1.2.1.14` | `ospfNbrState` (`.14.10.1.6`): 8 is `full` |
| `bgpd` | BGP4-MIB (RFC 4273) | `.1.3.6.1.2.1.15` | `bgpPeerState` (`.15.3.1.2`): 6 is `established` |

The management station in this lab has no copy of OSPF-MIB or BGP4-MIB to translate names (they are older Internet Engineering Task Force (IETF) MIBs that net-snmp doesn't ship), so it prints them as numbers under `SNMPv2-SMI::mib-2`: `mib-2.15.3.1.2.10.0.1.1` is `bgpPeerState` for the peer 10.0.1.1. Reading such a name is lab `snmp-reading-mibs`.

### The socket's permissions

`snmpd` creates the AgentX socket. By default it makes the directory `/var/agentx` readable only by root, and FRR's daemons run as the user `frr`, so they can't connect. `agentXPerms 0660 0755 frr frr` (snmpd.conf(5)) sets the socket's mode, the directory's mode, and their owner and group. FRR's daemons retry the connection every few seconds, so they connect soon after the master is fixed.

### BGP's notifications

BGP4-MIB defines two notifications (RFC 4273 §4):

| Notification | object identifier (OID) | Sent when |
|---|---|---|
| `bgpEstablishedNotification` | `.1.3.6.1.2.1.15.0.1` | a session reaches Established |
| `bgpBackwardTransNotification` | `.1.3.6.1.2.1.15.0.2` | a session goes from a higher state to a lower one, including dropping from Established |

Both carry the peer's address, its last error code (`bgpPeerLastError`) and its new state. FRR sends them when `agentx` is on (`bgp snmp traps rfc4273` is on by default). OSPF-MIB has its own (`ospfNbrStateChange`, `.1.3.6.1.2.1.14.16.2.2`).

## Part 1 — r1's routing, through the master agent

### The idea

Make `r1`'s `snmpd` a master agent, let FRR's daemons connect, and add the routing subtrees to `monView` so `mon` (and `lab-ro`) can read them.

```show
title: Who answers what on r1
text: "The master agent's own table of who registered which subtree (nsModuleTable), read from r1 in a run of this lab."
simplifies: "Subtrees grouped by subagent and written under mib-2 (.1.3.6.1.2.1), the experimental one under .1.3.6.1; snmpd's own modules cut to the ones this series reads."
scene:
  type: table
  from: "snmp-scale-agentx, nsModuleTable on r1, net-snmp 5.9.4 and FRR 10.4.1"
tables:
  "r1's registrations":
    columns: [who, subtrees, MIB]
    rows:
      - [snmpd itself, ".1, .2, .31 (and more)", "system, interfaces, ifMIB"]
simulate:
  - caption: "Before FRR connects, only snmpd's own modules are registered: system, the interface tables, and the IP, Transmission Control Protocol (TCP) and UDP groups from the kernel."
    mark: {"r1's registrations": {"snmpd itself": info}}
  - caption: "zebra connects as AgentX subagent 7 and registers the IP forwarding table."
    tables: {"r1's registrations": {set: [["subagent 7: zebra", ".4.24", IP-FORWARD-MIB]]}}
    mark: {"r1's registrations": {"subagent 7: zebra": ok}}
  - caption: "ospfd connects as subagent 9 and registers OSPF-MIB."
    tables: {"r1's registrations": {set: [["subagent 9: ospfd", ".14", OSPF-MIB]]}}
    mark: {"r1's registrations": {"subagent 9: ospfd": ok}}
  - caption: "bgpd connects as subagent 11 and registers BGP4-MIB, plus the MPLS Layer 3 VPN MIB and an experimental BGP subtree it also serves."
    tables: {"r1's registrations": {set: [["subagent 11: bgpd", ".15, .10.166.11, exp. .3.5.1", "BGP4, MPLS L3VPN, BGP4v2 draft"]]}}
    mark: {"r1's registrations": {"subagent 11: bgpd": ok}}
```

**Task 1.** On `r1`, make `snmpd` a master agent that `frr` may connect to, and add OSPF-MIB and BGP4-MIB to `monView`:

```bash on:r1
snmpd-ctl stop
cat >> /etc/snmp/snmpd.conf <<'CONF'
master       agentx
agentXPerms  0660 0755 frr frr
view   monView     included  .1.3.6.1.2.1.14
view   monView     included  .1.3.6.1.2.1.15
CONF
rm -rf /var/agentx
snmpd-ctl start
ls -ld /var/agentx /var/agentx/master
```

- `master agentx`: also listen for subagents, on `/var/agentx/master` by default.
- `agentXPerms 0660 0755 frr frr`: the socket's mode, the directory's mode, owner, group.
- `rm -rf /var/agentx`: the directory a run without `agentXPerms` left behind still has root's permissions; `snmpd` makes it anew.

Then tell FRR's daemons to connect:

```on:r1
configure terminal
agentx
end
write memory
```

Read `r1`'s BGP peer state and OSPF neighbor state from `nms`, as `mon`:

```bash on:nms
M="-v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass"
snmpwalk $M 192.168.2.1 .1.3.6.1.2.1.15.3.1.2
snmpwalk $M 192.168.2.1 .1.3.6.1.2.1.14.10.1.6
```

### What happened

`mib-2.15.3.1.2.10.0.1.1 = INTEGER: 6`: the peer 10.0.1.1 is `established`. `mib-2.14.10.1.6.10.0.1.1.0 = INTEGER: 8`: the OSPF neighbor at 10.0.1.1 is `full`. The request went to `snmpd` on port 161, which checked `mon`'s user and view, then asked `bgpd` and `ospfd` over the socket. If the walk comes back empty, the daemons haven't connected yet; they retry every few seconds, and `ls -l /var/agentx` should show the socket owned by `frr`.

```quiz
question: "snmpd runs as master agentx, but /var/agentx is root's with mode 0700. What does nms get for bgpPeerState?"
choices:
  - text: "No Such Object: bgpd can't connect, so nothing registered BGP4-MIB"
    correct: true
    why: "The master answers only for what's registered; FRR keeps retrying in the background."
  - text: "An authorizationError"
    why: "VACM allowed it; there's just no one to answer."
  - text: "The value, because snmpd reads bgpd's memory"
    why: "The master knows only what a subagent tells it over AgentX."
```

## Part 2 — The same on r2

### The idea

`r2`'s agent listens on all its addresses with the community `lab-ro`, which sees the whole tree (lab 1). Do the mirror image there.

**Task 2.** On `r2`, make `snmpd` a master agent for `frr`, and turn on AgentX in FRR:

```bash on:r2
snmpd-ctl stop
cat >> /etc/snmp/snmpd.conf <<'CONF'
master       agentx
agentXPerms  0660 0755 frr frr
CONF
rm -rf /var/agentx
snmpd-ctl start
```

```on:r2
configure terminal
agentx
end
write memory
```

```bash on:nms
snmpbulkwalk -v2c -c lab-ro 10.255.0.2 .1.3.6.1.2.1.15.3.1.2
snmpbulkwalk -v2c -c lab-ro -Cr10 10.255.0.2 .1.3.6.1.2.1.4.24.4.1.7 | head
```

- `.1.3.6.1.2.1.4.24.4.1.7` is `ipCidrRouteProto` in IP-FORWARD-MIB: one row per route, saying where it came from. (RFC 4292 later replaced this table with `inetCidrRouteTable`, which also holds IPv6; FRR's `zebra` serves the older one.)

```show
title: One request, two programs
text: "How r2 answers nms's request for bgpPeerState, from a run of this lab."
simplifies: "One varbind; AgentX's open and register messages happened when bgpd started."
scene:
  type: ladder
  parties: [{nms: "nms (manager)"}, {snmpd: "snmpd (master)"}, {bgpd: "bgpd (subagent)"}]
  from: "snmp-scale-agentx, net-snmp 5.9.4 and FRR 10.4.1 on r2"
simulate:
  - caption: "nms asks r2's agent on UDP 161, with the community lab-ro."
    send:
      - {from: nms, to: snmpd, label: "GetBulk .15.3.1.2", pdu: {proto: SNMPv2c GetBulkRequest, community: lab-ro, OID: ".1.3.6.1.2.1.15.3.1.2"}}
  - caption: "snmpd checks the community's view, then finds that bgpd registered .1.3.6.1.2.1.15. It forwards the request over the AgentX socket."
    send:
      - {from: snmpd, to: bgpd, label: "AgentX GetBulk", pdu: {proto: AgentX GetBulk-PDU, socket: /var/agentx/master}}
  - caption: "bgpd looks up its peer and answers: 10.0.1.0 is established (6)."
    send:
      - {from: bgpd, to: snmpd, label: "AgentX Response", color: "#2b8a3e", pdu: {proto: AgentX Response-PDU, value: "mib-2.15.3.1.2.10.0.1.0 = 6"}}
  - caption: "snmpd sends the answer to nms as its own. nms can't tell which program answered."
    send:
      - {from: snmpd, to: nms, label: "Response", color: "#2b8a3e", pdu: {proto: SNMPv2c Response, value: "bgpPeerState 10.0.1.0 = 6"}}
```

### What happened

`r2`'s peer 10.0.1.0 is `established` (6), and the route-protocol column lists each route with a number: 2 is `local` (connected), 13 is `ospf` and 14 is `bgp`, numbers kept in the IANA Routing Protocol MIB (IANA-RTPROTO-MIB). A monitoring system can now graph how many routes each router learns from BGP, which would fall sharply in a leak or a session loss.

```quiz
question: "Where does the community lab-ro get checked when nms reads r2's BGP peers?"
choices:
  - text: "In snmpd, the master: subagents never see the manager's credentials"
    correct: true
    why: "USM and VACM are the master's job; the subagent only gets the request."
  - text: "In bgpd, which keeps its own communities"
    why: "Subagents don't speak SNMP to managers at all."
  - text: "Nowhere: AgentX bypasses security"
    why: "The request still came through snmpd's checks."
```

## Part 3 — A BGP trap when a session drops

### The idea

`r1`'s notifications already go to `nms` (lab 4). With `bgpd` connected, it sends BGP's own notifications through the same master. Take the session down from `r2`'s side and watch `nms`.

**Task 3.** On `r2`, shut down the BGP session to `r1`, wait, and bring it back:

```on:r2
configure terminal
router bgp 65002
 neighbor 10.0.1.0 shutdown
end
```

```on:r2
configure terminal
router bgp 65002
 no neighbor 10.0.1.0 shutdown
end
```

```bash on:nms
grep -E 'mib-2\.15\.0\.[12]' /var/log/snmptraps.log | tail -n 4
```

```show
title: The session drops, and comes back
text: "Watch r1–nms with the SNMP preset while r2 shuts the session and opens it again: bgpd's notifications, sent by snmpd."
live:
  link: r1:eth2
  filter: SNMP
```

### What happened

Two notifications from 192.168.2.1. The first is `mib-2.15.0.2`, `bgpBackwardTransNotification`: the peer 10.0.1.1, a last error of `06 02` (Cease, administrative shutdown: RFC 4486 §4), and a new state of `idle` (1). The second, seconds after `no shutdown`, is `mib-2.15.0.1`, `bgpEstablishedNotification`, state 6. Each arrives at least twice, as an inform with `lab-trap` and as an SNMPv3 trap from `traps`: the master sends subagents' notifications to every destination it has.

Now an outage on `r2` is three alarms, not one: the link, the OSPF neighbor and the BGP session. Lab `obs-noc` is about turning that into one incident.

```quiz
question: "bgpPeerLastError in the backward-transition notification is 06 02. What does that tell the person on call?"
choices:
  - text: "The peer closed the session on purpose: Cease, administrative shutdown"
    correct: true
    why: "Error code 6 is Cease; subcode 2 is Administrative Shutdown (RFC 4486)."
  - text: "The hold timer expired"
    why: "That is code 4."
  - text: "The link went down"
    why: "A link loss would show the hold timer or no error at all, with a linkDown beside it."
```

## Verify

```console
labctl check snmp-scale-agentx
```

## Implementation notes

<details class="deeper"><summary>Going deeper: AgentX and other ways in</summary>

- AgentX runs over a Unix socket here; it can also run over Transmission Control Protocol (TCP) port 705 (RFC 2741 §8). A local socket keeps subagents on the router.
- Older ways to extend an agent are the SNMP Multiplexing protocol, SMUX (RFC 1227, which early FRR and Quagga used), and net-snmp's `pass` and `extend`, which run a program per request. AgentX replaced SMUX in FRR.
- Juniper and Cisco agents serve their routing MIBs from inside one agent process; the MIBs and notifications are the same IETF ones, so a manager that reads BGP4-MIB from FRR reads it from them too.
- The daemons in this lab's image start with `-M snmp` (see `/etc/frr/daemons`); without it, `agentx` in the config is accepted but does nothing.

</details>

## Security lens

- The AgentX socket lets any local program that can open it register MIB subtrees and answer for them. Keep its permissions to the daemons' group, as `agentXPerms` does here.
- BGP and OSPF tables say a lot about a network: peers, autonomous system (AS) numbers, prefixes. Add them only to views of users who need them, and only at `authPriv`.
- BGP notifications are worth alerting on, but a malicious peer that flaps a session can flood a receiver with them; rate-limit at the receiver, not the sender.

## Further consideration

1. With AgentX, the same SNMP view rules apply to interface and routing data. What other subtree on this router would you keep out of every monitoring view, and why?
2. A BGP session's state can also be read with `show bgp summary json` over Secure Shell (SSH), or streamed with gNMI (`obs-telemetry`). What does SNMP still do better here?

## Reference

- [RFC 2741 §1, §6, §8](https://www.rfc-editor.org/rfc/rfc2741): master agents, subagents, registration, transports (Concepts, Implementation notes)
- [RFC 4273 §4](https://www.rfc-editor.org/rfc/rfc4273#section-4): BGP4-MIB, bgpPeerState and its notifications (Concepts, Parts 1 and 3)
- [RFC 4750](https://www.rfc-editor.org/rfc/rfc4750): OSPF-MIB, ospfNbrState and its notifications (Concepts, Part 1)
- [RFC 2096](https://www.rfc-editor.org/rfc/rfc2096): IP-FORWARD-MIB, ipCidrRouteTable and ipCidrRouteProto (Part 2)
- [RFC 4292](https://www.rfc-editor.org/rfc/rfc4292): the newer inetCidrRouteTable (Part 2)
- [RFC 4486 §4](https://www.rfc-editor.org/rfc/rfc4486#section-4): Cease subcodes, 2 is Administrative Shutdown (Part 3)
- [IANA-RTPROTO-MIB](https://www.iana.org/assignments/ianaiprouteprotocol-mib/ianaiprouteprotocol-mib): route protocol numbers (Part 2)
- [FRR: SNMP Support](https://docs.frrouting.org/en/latest/snmp.html): `agentx`, `-M snmp`, the MIBs each daemon serves (Concepts)
- [net-snmp snmpd.conf(5)](http://www.net-snmp.org/docs/man/snmpd.conf.html): `master agentx`, `agentXPerms`, `agentXSocket` (Part 1)
