# IP services basics

A router does more than forward packets. It shares one public address among a whole office,
decides which traffic may pass, lets engineers log in safely, keeps the right time and reports what
it sees. These are the **IP services**, and every network you'll ever look after runs them. This
lesson gives you the ideas behind the module's labs, with no commands.

## Sharing addresses

There are only about four billion Internet Protocol (IP) version 4 addresses, far fewer than the
devices that want one. So homes and offices number their machines with **private** addresses, the
Request for Comments (RFC) 1918 blocks such as `192.168.1.0/24`, which anyone may reuse and the
Internet never carries. To reach the Internet, they borrow the router's one **public** address.

**Network Address Translation (NAT)** is that borrowing. As a packet leaves, the router rewrites its
private source address to a public one, and writes down what it did. When the reply comes back to
the public address, the router looks up its note and puts the private address back.

The router's **inside** interface faces the private network; its **outside** interface faces the
Internet. Translation happens as packets cross between them.

## Many hosts, one address: PAT

With one public address and a hundred laptops, rewriting the address alone isn't enough: two replies
to the same public address would be indistinguishable. **Port Address Translation (PAT)** rewrites
the source port as well, giving each conversation its own port on the public address. Most home
routers do exactly this, and call it NAT.

| Inside (private) | Outside (public) | Remote server |
|---|---|---|
| `192.168.1.10:51734` | `203.0.113.5:40001` | `198.51.100.7:443` |
| `192.168.1.11:51734` | `203.0.113.5:40002` | `198.51.100.7:443` |
| `192.168.1.10:51990` | `203.0.113.5:40003` | `192.0.2.80:443` |

The two laptops picked the same client port, 51734, by chance. The router gave them different
outside ports, so their replies don't mix. It's like a company switchboard: every call goes out
from the same main number, and the operator remembers which extension each call belongs to.

```mermaid
sequenceDiagram
  participant L as laptop 192.168.1.10
  participant R as router (PAT)
  participant S as server 198.51.100.7
  L->>R: from 192.168.1.10:51734
  R->>S: from 203.0.113.5:40001
  S->>R: to 203.0.113.5:40001
  R->>L: to 192.168.1.10:51734
```

## What NAT breaks

The table only gets a row when someone inside starts a conversation. A connection from the Internet
to `203.0.113.5` finds no row, so the router doesn't know which inside host it's for, and drops it.
That's why a server behind NAT needs a **static NAT** entry, or a **port forward**: a permanent row,
"anything arriving on port 443 goes to `192.168.1.20`".

NAT also hides who did what. A complaint about `203.0.113.5` at 14:02 could be any of a hundred
laptops, unless the router logged its translations, and logged them with the right time.

## Filtering traffic: ACLs

An **Access Control List (ACL)** is an ordered list of rules, each saying "permit" or "deny" for
traffic that matches it. A rule can match on the source and destination addresses, the protocol,
and the ports. A router applies an ACL to an interface, in one direction: traffic coming **in**, or
traffic going **out**.

The router reads the list from the top and stops at the **first** rule that matches. Order matters:
a broad rule above a narrow one **shadows** it, and the narrow rule never runs. And at the bottom of
every list sits an invisible rule, the **implicit deny**: anything that matched nothing is dropped.

```mermaid
flowchart TD
  P["packet"] --> R1{"rule 10:<br/>matches?"}
  R1 -- yes --> A1["permit or deny,<br/>and stop"]
  R1 -- no --> R2{"rule 20:<br/>matches?"}
  R2 -- yes --> A2["permit or deny,<br/>and stop"]
  R2 -- no --> D["no match:<br/>implicit deny"]
```

| Rule | Action | Matches |
|---|---|---|
| 10 | permit | Transmission Control Protocol (TCP) from anywhere to `192.168.20.10` port 443 |
| 20 | deny | anything from `10.0.0.0/8` |
| 30 | permit | anything from `192.168.10.0/24` |
| (hidden) | deny | everything else |

It's like a guest list at a door, read from the top. The first line with your name decides; if
your name isn't there at all, you don't get in.

## Stateless and stateful

A plain ACL is **stateless**: it judges every packet on its own, with no memory. That makes return
traffic awkward. If inside hosts may browse the web, the replies coming back in must be permitted
too, and a stateless list can only guess which packets are replies.

A **stateful** filter, the heart of every firewall, remembers each conversation that was let out,
and lets in only packets that belong to one. A reply from the web server is allowed; the same
packet arriving out of nowhere isn't. Routers usually run stateless lists; firewalls and Linux hosts
run stateful ones.

## Logging in safely: SSH

Every device has to be managed: someone logs in to change it or look at it. The old way, Telnet,
sends everything in plain text, passwords included, so anyone on the path can read them. **Secure
Shell (SSH)** encrypts the whole session and proves the device is the one you meant to reach. Files
travel the same safe way, with the Secure Copy Protocol (SCP) or the SSH File Transfer Protocol
(SFTP).

## Who are you, and what may you do? AAA

A username and password stored on each device, a **local user**, works for one box. With five
hundred boxes, adding a new engineer or removing one who left means five hundred changes.
**Authentication, Authorisation and Accounting (AAA)** moves those decisions to a central server:

- **Authentication:** who are you? Check the password once, centrally.
- **Authorisation:** what may you do? Look at everything, or change it too?
- **Accounting:** what did you do? A record of each login and command.

Two protocols carry the questions to the server. The **Remote Authentication Dial-In User Service
(RADIUS)** is the common one, also used for Wi-Fi and remote-access logins. The **Terminal Access Controller
Access-Control System Plus (TACACS+)** was built for device logins and can approve each command
separately.

If the server can't be reached, nobody could log in, including the engineer sent to fix it. So
devices keep a **fallback**: a local emergency account that only works when AAA is down.

```mermaid
sequenceDiagram
  participant E as engineer
  participant R as router
  participant A as AAA server
  E->>R: log in as alex
  R->>A: is alex's password right?
  A->>R: yes, may change config
  R->>E: welcome
  R->>A: alex logged in at 09:14
```

## Keeping time: NTP

Logs from twenty devices are only useful if their clocks agree. If one router is four minutes slow,
its "link down" appears after the outage it caused, and you chase the wrong box. Certificates and
some logins also fail when a clock is far off.

The **Network Time Protocol (NTP)** keeps clocks in step by asking a time server, and correcting for
how long the question took to travel. Servers are arranged in **strata**: stratum 1 is wired to an
atomic or satellite clock, stratum 2 asks stratum 1, and so on. Devices are normally set to the same
time zone, or to universal time, so their logs line up.

## Reporting events: syslog

When something happens on a device, a link going down or a login failing, it writes a message.
**Syslog** is the standard way to send those messages to a central log server, so you can search
one place instead of logging in to every box. Each message carries a **severity** from 0 to 7, and
a **facility** saying which part of the device it came from.

| Severity | Name | Example |
|---|---|---|
| 0 | emergency | the device is unusable |
| 2 | critical | a power supply has failed |
| 3 | error | an interface's hardware fault |
| 4 | warning | an interface is dropping packets |
| 5 | notice | a link went down |
| 6 | informational | an engineer logged in |
| 7 | debug | step-by-step detail, only while fixing |

Lower is worse. A log server set to keep severity 4 and below keeps warnings and everything more
serious.

## Asking for numbers: SNMP

Syslog tells you when something happens. To draw a graph of traffic or temperature, a monitoring
system needs numbers, every minute. The **Simple Network Management Protocol (SNMP)** lets it ask:
a **get** reads one value, a **walk** reads a whole branch of them, and a **trap** is the device
speaking first, "my fan has stopped".

Each value has a numbered place in a tree, described in a **Management Information Base (MIB)**,
a published list of what can be asked. Interface counters, for example, have the same place on
every vendor. Newer devices describe their data with Yet Another Next Generation (YANG) models
instead, which the automation module uses. SNMP version 3 adds the passwords and encryption the
older versions lack.

```mermaid
sequenceDiagram
  participant M as monitoring server
  participant R as router
  M->>R: get: bytes in on e1-1?
  R->>M: 81,920,334
  R->>M: trap: link e1-2 down
```

## Check your understanding

1. Two laptops behind one public address both talk to the same web server, from the same client
   port. How does the router tell the replies apart?

   <details class="deeper"><summary>Answer</summary>

   PAT gives each conversation its own outside port on the public address. Replies come back to
   different ports, and the translation table maps each one to its laptop.

   </details>

2. An ACL's first rule permits anything from `10.0.0.0/8`, and its second denies `10.1.1.5`. Is
   traffic from `10.1.1.5` blocked?

   <details class="deeper"><summary>Answer</summary>

   No. The first rule already matches it, and the router stops reading there. The deny is
   shadowed; it would have to come first.

   </details>

3. The AAA server is down for maintenance. Can an engineer still log in to a router?

   <details class="deeper"><summary>Answer</summary>

   Only if the router has a local fallback account, which works while AAA can't be reached.
   Without one, nobody gets in.

   </details>

4. Two routers' logs show a link going down on one a minute after a crash on the other, but the
   crash was caused by the link. What's the first thing to check?

   <details class="deeper"><summary>Answer</summary>

   The clocks. If the routers aren't both synchronised with NTP, their timestamps can't be
   compared, and the order of events in the logs can be wrong.

   </details>

## Where you'll see this

- `services-nat`: inside and outside, static NAT, PAT and the translation table, and what breaks.
- `services-acls`: rule order, the implicit deny, matching on addresses and ports, stateless and
  stateful, and where to apply a list.
- `services-device-management`: SSH and file copies, local users and AAA, NTP.
- `services-logging-snmp`: syslog severities and facilities, central logging, SNMP get, walk and
  traps, MIBs and YANG.
- `services-ptp`: precise time with the Precision Time Protocol (PTP), the grandmaster, the offset sums, and clocks in the path.
- `services-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
