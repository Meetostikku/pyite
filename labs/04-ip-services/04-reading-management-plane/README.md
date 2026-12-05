# Running routers: secure access, central accounts and monitoring

A network of five hundred routers is run by a handful of people. They log in to fix things, copy
files on and off, need to know who changed what, and want to hear about a failure before the users
do. This lesson covers the protocols behind all of that: the **management plane**. It has no
commands; `services-device-management` and `services-logging-snmp` put it into practice.

## The management plane

A router's work splits three ways. The **data plane** forwards users' packets. The **control
plane** runs routing protocols to decide where they go. The **management plane** is how people and
tools run the router: logins, configuration, file transfer, accounts, time, logs and counters.

Management traffic is tiny, but whoever controls it controls the router, so networks protect it
twice over:

- **Out-of-band management**: a separate network, often with its own switches and even its own
  Internet link, that only carries management traffic. If the main network is broken, the way in
  still works. On SR Linux, the `mgmt` network instance is that separate world.
- **In-band management**: reaching the router over the networks it routes. Simpler and cheaper,
  but a routing mistake can lock you out, and every user's packet shares the path with yours.

Most networks use out-of-band where they can and in-band as the fallback, and protect both with
filters that only let the operations networks reach the router's services.

## Secure Shell

### What Telnet got wrong

Telnet, the original remote login, sends everything, password included, in clear text. And it
can't tell you whether the box that answered is really your router. **Secure Shell (SSH)** fixes
both. It runs over the Transmission Control Protocol (TCP), port 22, and is built in three layers
(Request for Comments, RFC, 4251):

| Layer | RFC | Job |
|---|---|---|
| transport | 4253 | exchange version lines, agree on algorithms, run the key exchange, prove the server's identity, then encrypt and protect everything |
| user authentication | 4252 | prove who the user is |
| connection | 4254 | run several **channels** in the one connection: a shell, a single command, file transfer, forwarded ports |

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: SSH-2.0-OpenSSH_9.2 (version line, clear text)
  S->>C: SSH-2.0-OpenSSH_9.2
  C->>S: KEXINIT: the algorithms I support
  S->>C: KEXINIT: the algorithms I support
  C->>S: key exchange, client half
  S->>C: key exchange, server half, signed with the host key
  Note over C,S: both now hold the same session keys, and everything after is encrypted
  C->>S: user alex, public key, signature
  S->>C: success
  C->>S: open a channel: shell
```

### Two proofs

**The server proves itself** with its **host key**. During the key exchange, the server signs the
exchange with that key. The client checks the signature and looks up the key in its list of known
servers (`~/.ssh/known_hosts`). If the key is new, the client shows a **fingerprint**, a short hash
such as `SHA256:…`, and asks. If the key has *changed*, the client refuses loudly: either the
router was rebuilt, or someone is in the middle. Accepting a new key the first time is called
**trust on first use**, and it's why careful teams check fingerprints against a list, or use SSH
certificates signed by a team authority.

**The user proves themselves** with a password or, better, a **key pair**. The private key never
leaves the user's laptop; the router stores only the public key. To log in, the client signs data
that includes this session's unique identifier, and the router checks the signature against the
stored public key (RFC 4252 §7). An eavesdropper learns nothing reusable, and a stolen router
configuration holds no secret that opens other routers.

### Files, the safe way

Engineers copy configurations off routers and software images on to them. The old tools are unsafe:
the **Trivial File Transfer Protocol** (TFTP, User Datagram Protocol (UDP) port 69) has no login at
all, and the **File Transfer Protocol** (FTP, TCP 21) sends passwords in clear text. The **Secure
Copy Protocol** (SCP) and **SFTP** (SSH File Transfer Protocol) are just channels inside an SSH connection, so they
inherit its encryption, its host-key check and its key login. Current OpenSSH runs `scp` over the
SFTP protocol underneath.

## Central accounts: AAA

### Three questions

Local accounts on every router don't scale: when someone leaves, one forgotten router keeps their
door open. **Authentication, Authorisation and Accounting** (AAA) moves three questions to a
central server:

| Question | Name | Example answer |
|---|---|---|
| Who are you? | authentication | "bob, password correct" |
| What may you do? | authorisation | "read-only" |
| What did you do? | accounting | "bob ran `show interface` at 14:02:07 from 192.168.1.10" |

The router is the **client** of the AAA server; the person logging in never talks to the server
directly.

### RADIUS

The **Remote Authentication Dial-In User Service** (RADIUS, RFC 2865) runs over UDP: port 1812
for authentication and authorisation together, 1813 for accounting (RFC 2866). Each packet has a
fixed 20-byte head and then **attributes**:

```figure
type: header
title: RADIUS packet (RFC 2865 §3)
fields:
  - {name: Code, bits: 8, about: "Packet type (1 Access-Request, 2 Access-Accept, 3 Access-Reject, 4 Accounting-Request)"}
  - {name: Identifier, short: ID, bits: 8, about: "Pairs a reply with its request"}
  - {name: Length, bits: 16, about: "Whole packet length in bytes (20 to 4096)"}
  - {name: Authenticator, bits: 128, highlight: true, about: "Random value in Access-Request; MD5 hash with shared secret in replies"}
  - {name: Attributes, bytes: var, about: "Zero or more Type-Length-Value attributes"}
```

```figure
type: header
title: RADIUS attribute format (RFC 2865 §5)
fields:
  - {name: Type, bits: 8, about: "Attribute number (e.g. 1 User-Name, 2 User-Password, 26 Vendor-Specific)"}
  - {name: Length, bits: 8, about: "Attribute length in bytes, including Type and Length"}
  - {name: Value, bytes: var, about: "Attribute data (length minus 2 bytes)"}
```

| Field | Size | Meaning |
|---|---|---|
| Code | 1 byte | `1` Access-Request, `2` Access-Accept, `3` Access-Reject, `4` Accounting-Request, `5` Accounting-Response, `11` Access-Challenge |
| Identifier | 1 byte | pairs a reply with its request |
| Length | 2 bytes | the whole packet, 20 to 4,096 bytes |
| Authenticator | 16 bytes | a random number in an Access-Request; in a reply, a Message Digest 5 (MD5) hash over the reply, the request's authenticator and the shared secret |
| Attributes | variable | type, length and value: `User-Name` (1), `User-Password` (2), `NAS-IP-Address` (4), `Vendor-Specific` (26) and many more |

The router and server share a **secret** that never crosses the wire. It hides the password (the
password is XORed with an MD5 hash of the secret and the request authenticator) and it proves
replies came from the real server. Everything else, the user name included, is readable.

Authorisation arrives in the same Access-Accept, as attributes: a role, a privilege level, a list
of allowed commands. Vendors define their own through **Vendor-Specific Attributes** (type 26,
followed by the vendor's registered number, such as Nokia's 6527).

RADIUS's weak spot is its age. MD5 is broken for this kind of use, and in 2024
the **BlastRADIUS** attack showed that someone in the path between router and server can forge an
Access-Accept. The fix is a **Message-Authenticator** attribute, a hash-based message authentication code
(HMAC) over the whole packet, in
every message; the longer-term answer is RADIUS over Transport Layer Security (TLS), called RadSec
(RFC 6614).

### TACACS+

The **Terminal Access Controller Access-Control System Plus** (TACACS+, RFC 8907) was built for
exactly this job: people logging in to network devices.

| | RADIUS | TACACS+ |
|---|---|---|
| Transport | UDP 1812, 1813 | TCP 49 |
| What's hidden | the password only | the whole body |
| The three A's | authentication and authorisation in one reply | three separate exchanges |
| Per-command approval | not really | yes: the router can ask before every command |
| Common use | Wi-Fi, Virtual Private Networks (VPNs), device logins | device logins |

TACACS+ hides its body with an MD5-based pad that RFC 8907 itself calls obfuscation, not
encryption, so it too belongs on a protected path.

### Method lists and falling back

Every AAA setup answers the question "what if the server is down?". The router holds an ordered
**method list**, such as "the RADIUS servers, then local accounts". Two different events can happen
at each step:

- The server **answers**: accept or reject.
- The server **doesn't answer**: no reply before the timeout.

Falling back on silence is what keeps you in when the server is down. Falling back on a *reject*
is a different decision, and a dangerous one: it means a local account works even when the central
server just said no. Vendors make different choices here by default, so it's always worth reading
what yours does.

## Logs: syslog

### One line per event

**Syslog** is the simplest idea in this lesson: every time a device writes a log message, it also
sends a copy to a server. Classic syslog uses UDP port 514 (RFC 5426), with no reply and no
retries, so the device never knows if anyone heard. Syslog over TCP (RFC 6587) and over TLS on port
6514 (RFC 5425) add reliability and privacy.

Each message starts with a **priority value** (PRI) in angle brackets that combines two numbers:
`PRI = facility × 8 + severity`. The **facility** says which part of the system wrote it: `kern`
(0), `auth` (4), `daemon` (3), and `local0` to `local7` (16 to 23), which vendors use as they
choose. The **severity** says how bad it is:

| Severity | Name | Severity | Name |
|---|---|---|---|
| 0 | emergency | 4 | warning |
| 1 | alert | 5 | notice |
| 2 | critical | 6 | informational |
| 3 | error | 7 | debug |

To decode `<180>`: 180 ÷ 8 = 22 remainder 4, so facility 22 (`local6`), severity 4 (warning).
Lower is worse, so "informational and above" means 0 to 6. The modern format (RFC 5424) then adds
a version, a full timestamp with time zone, the host and program name, and optional structured
data; the older Berkeley Software Distribution (BSD) format (RFC 3164) has no year and no time zone.

Central logging only helps if the timestamps agree (which is why the next lesson matters) and if
someone filters the noise: one busy router can send thousands of lines an hour.

## Numbers: SNMP

### Managers and agents

The **Simple Network Management Protocol** (SNMP) lets a monitoring server, the **manager**, read
values from each device's **agent** (RFC 3411). Queries go to UDP port 161 on the agent;
unsolicited notifications go to UDP port 162 on the manager.

Every value lives at an address in a single worldwide tree, its **Object Identifier** (OID), such as
`1.3.6.1.2.1.1.5.0` for the device name. A **Management Information Base** (MIB) is a document that
defines one branch: each value's name, number, type and meaning. A scalar value ends in `.0`; a
table row ends in its index, such as the interface number.

| Operation (RFC 3416) | Sent by | Purpose |
|---|---|---|
| GetRequest | manager | read named values |
| GetNextRequest | manager | read the next value after a given OID: repeated, it **walks** a branch |
| GetBulkRequest | manager | many GetNexts in one exchange |
| SetRequest | manager | change a value (rarely used for configuration) |
| Response | agent | the answer, or an error |
| SNMPv2-Trap | agent | an event, unasked and unacknowledged |
| InformRequest | agent | an event the manager must acknowledge |

### Polling and traps

Most of what a monitoring system graphs comes from **counters** that only go up, such as bytes in on
an interface. The manager polls every minute or so, subtracts the last value and divides by the
time between polls. The 64-bit "high capacity" counters (`ifHCInOctets`) matter: a 32-bit byte
counter wraps after about 4.3 gigabytes, which a 10 Gbit/s link fills in under four seconds, faster than
anyone polls.

Polling misses whatever happens between polls, so agents also send **traps** when something
happens: a link down, a power supply failed. A trap's first two values are always `sysUpTime.0`
(when) and `snmpTrapOID.0` (what). A trap is fire-and-forget; an **inform** is acknowledged and
resent until it is.

### Versions and security

| Version | Access control | Protection |
|---|---|---|
| SNMPv1, v2c | a **community** string, like a shared password | none: the community travels in clear text |
| SNMPv3 | named users (User-based Security Model, USM, RFC 3414) and views of the tree (View-based Access Control Model (VACM), RFC 3415) | `authNoPriv`: signed, replays refused; `authPriv`: signed and encrypted |

Many devices ship with the community `public`, and scanners try it first. Even read-only access
leaks interface names, addresses and neighbours, so v2c belongs only on a protected management
network, and v3 everywhere else.

## After SNMP: models and streaming

SNMP can only show what someone wrote a MIB for, and polling caps how fresh the data is. Modern
routers describe all their configuration and state in **YANG** (Yet Another Next Generation) data
models (RFC 7950) and can
**stream** it: the collector subscribes once, over the gRPC Network Management Interface (gNMI),
and the router sends updates every few seconds, or the moment something changes. Paths are readable
(`/interface[name=ethernet-1/1]/statistics/in-octets`), and the same models drive configuration.
SNMP isn't going anywhere, since every tool speaks it, but new automation is built on models.

## Check your understanding

1. You connect to a router you've logged in to many times, and SSH refuses: the host key has
   changed. What are the two possible explanations, and how do you tell them apart?

   <details class="deeper"><summary>Answer</summary>

   The router was rebuilt or its keys were regenerated, or someone is intercepting the connection.
   Check the new fingerprint against the router itself over a path you trust (its console, or the
   team's record of keys) before you accept it.

   </details>

2. Your security team wants every command an engineer types approved by the AAA server before it
   runs. Which protocol fits better, RADIUS or TACACS+, and why?

   <details class="deeper"><summary>Answer</summary>

   TACACS+. It keeps authorisation as its own exchange, so the router can ask "may bob run this?"
   for each command over the same TCP connection. RADIUS hands over the user's rights once, inside
   the Access-Accept.

   </details>

3. Decode `<34>` and `<190>`.

   <details class="deeper"><summary>Answer</summary>

   34 = 4 × 8 + 2: facility 4 (`auth`), severity 2 (critical). 190 = 23 × 8 + 6: facility 23
   (`local7`), severity 6 (informational).

   </details>

4. Your graphs show an interface at 0 bits per second for one minute in every few, on a busy 10
   Gbit/s link. What's the likely cause?

   <details class="deeper"><summary>Answer</summary>

   The poller is reading a 32-bit counter, which wraps several times between polls. Switch to the
   64-bit `ifHC…` counters.

   </details>

5. Why do link failures need traps (or streaming), even when you poll every minute?

   <details class="deeper"><summary>Answer</summary>

   A poll only shows the state at that moment. A link that fails and recovers between polls is
   invisible, and one that stays down is only noticed up to a minute late. A trap arrives as it
   happens.

   </details>

## Where you'll see this

- `services-device-management`: SSH with a key, SCP, RADIUS with roles and accounting, falling
  back safely.
- `services-logging-snmp`: syslog to a server, decoding PRI values, SNMP polling and walks, traps,
  SNMPv3.
- `auto-gnmi` and `auto-telemetry`: YANG models and streaming.

## Reference

- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251), [RFC 4252](https://www.rfc-editor.org/rfc/rfc4252), [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253), [RFC 4254](https://www.rfc-editor.org/rfc/rfc4254): the SSH architecture and its three layers
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865) and [RFC 2866](https://www.rfc-editor.org/rfc/rfc2866): RADIUS and RADIUS accounting
- [RFC 6614](https://www.rfc-editor.org/rfc/rfc6614): RADIUS over TLS
- [BlastRADIUS](https://www.blastradius.fail/): the 2024 attack on RADIUS's MD5 response authenticator
- [RFC 8907](https://www.rfc-editor.org/rfc/rfc8907): TACACS+
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424), [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426), [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425), [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587): syslog format and transports
- [RFC 3411](https://www.rfc-editor.org/rfc/rfc3411), [RFC 3414](https://www.rfc-editor.org/rfc/rfc3414), [RFC 3415](https://www.rfc-editor.org/rfc/rfc3415), [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416): SNMP architecture, USM, VACM and operations
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863): the Interfaces MIB and its 64-bit counters
- [RFC 7950](https://www.rfc-editor.org/rfc/rfc7950): YANG 1.1
