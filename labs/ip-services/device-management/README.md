# Managing devices safely

## Introduction

**What it is.** A router's management plane is how people and tools run it: logging in, copying
files, accounts and the clock its records are stamped with. Its traffic is few packets but high
stakes, because whoever controls it controls the router. This lab puts four pieces of it right on
one router: secure logins, safe file copies, central accounts with a record of who did what, and
the correct time.

**Where it came from.** Secure Shell (SSH) was one person's answer to passwords sent in clear text. Tatu Ylönen of SSH Communications Security presented
it at the Sixth Security Symposium in July 1996 "as a replacement for the existing rsh, rlogin,
rcp, rdist, and telnet protocols", noting that on an ordinary network "it is easy to record
passwords"; by March 1996 it was in use "at thousands of sites in at least 50 countries"
([Ylönen, 1996](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/)).

**Remote Authentication Dial-In User Service (RADIUS) and the Terminal Access Controller
Access-Control System (TACACS)** began with dial-up modems. RADIUS came out of Merit Network's 1991
search for dial-in servers ([Vollbrecht, History of the RADIUS Server](https://www.interlinknetworks.com/app_notes/History_of_RADIUS.htm)),
and its first Request for Comments (RFC), 2058 (January 1997), names the problem: managing
"dispersed serial line and modem pools for large numbers of users" from one central database
([RFC 2058 §1](https://www.rfc-editor.org/rfc/rfc2058.html#section-1)). TACACS goes back to the
dial-up access points of the ARPANET (the Advanced Research Projects Agency Network)
([RFC 1492](https://www.rfc-editor.org/rfc/rfc1492.html), July 1993). `services-reading-management-plane`
tells both stories in full.

**The Network Time Protocol (NTP)** has a long history. David Mills, then at M/A-COM Linkabit, published NTP
in RFC 958 in September 1985, "a protocol for synchronizing a set of network clocks using a set of
distributed clients and servers" that evolved from the older Time Protocol ([RFC 958](https://www.rfc-editor.org/rfc/rfc958.html)). `services-reading-network-time` tells
how it grew.

**Where this lab fits.** It puts `services-reading-management-plane` and
`services-reading-network-time` into practice, after the traffic labs `services-nat` and
`services-acls`. The next lab, `services-logging-snmp`, adds the other half of running routers:
hearing what they report. `services-router-protection` later limits who may reach these services
at all.

## Before you start

- `services-primer`: the ideas behind Secure Shell (SSH), central accounts and the Network Time Protocol.
- `basics-dns` helps too: names and addresses come up when you check who you're talking to.
- From the Basics and TCP modules: what a Transmission Control Protocol (TCP) connection and a port are,
  and that the User Datagram Protocol (UDP) sends datagrams without a connection.

## Scenario

You've joined a team that runs a few hundred routers. Today engineers reach `r1` only through its
management network, every router has the same shared `emergency` account, and nobody knows whose
change broke what last week. The clocks don't agree either. You'll put `r1` right, one piece at a
time: secure logins, a safe way to copy files off, central accounts with a record of who did what,
and the correct time.

<!-- only: srl -->
`r1` is an SR Linux router. `noc` is the operations server: it runs FreeRADIUS, a Remote
<!-- /only -->
<!-- only: frr -->
`r1` is a Linux router running FRR. Its management plane is the standard Linux one: OpenSSH, local accounts, Pluggable Authentication Modules (PAM) and chrony. `noc` is
the operations server: it runs FreeRADIUS, a Remote
<!-- /only -->
Authentication Dial-In User Service (RADIUS) server, and chrony, a Network Time Protocol (NTP)
server. `admin` is your laptop.

| Node | Role | Interfaces |
|---|---|---|
| `admin` | engineer's laptop, user `alex` (Secure Shell (SSH) key in `/root/.ssh`) | eth1 `192.168.1.10/24`, gateway `.1` |
<!-- only: srl -->
| `r1` | the router you manage (SR Linux) | e1-1 `192.168.1.1/24` → admin; e1-2 `192.168.2.1/24` → noc |
<!-- /only -->
<!-- only: frr -->
| `r1` | the router you manage (FRR on Linux) | eth1 `192.168.1.1/24` → admin; eth2 `192.168.2.1/24` → noc |
<!-- /only -->
| `noc` | RADIUS (udp 1812 and 1813) and NTP (udp 123) server | eth1 `192.168.2.10/24` |

The test accounts in this lab: `alex` (an SSH key, made for this lab), `bob` with password
`bob-lab-pass` (on the RADIUS server), and the local `emergency` account with password
`emergency-lab-pass`.

## Concepts for this lab

This section covers what the four Parts use: SSH, central accounts with RADIUS, and NTP.
`services-reading-management-plane` and `services-reading-network-time` go deeper.

### Three jobs, three planes

A router does three different kinds of work, and engineers call each a **plane**:

| Plane | What it does | Examples |
|---|---|---|
| data plane | forwards the packets users send | everything passing through `r1` |
| control plane | works out where to send them | routing protocols |
| **management plane** | lets people and tools run the router | logins, file copy, central accounts, time, logging |

This lab is all management plane. Its traffic is few packets but high stakes: whoever controls it
controls the router. A network can keep it on a separate **out-of-band** management network.
<!-- only: srl -->
SR Linux does the same with its `mgmt` network instance. Reaching the router over the networks it
<!-- /only -->
<!-- only: frr -->
`r1`'s SSH server starts out listening only on eth0, the lab's management network. Reaching the router over the networks it
<!-- /only -->
routes, as you'll do from `admin`, is called **in-band** management.

### How an SSH connection is built

SSH is three protocols stacked inside one Transmission Control Protocol (TCP) connection to port
22:

| Layer | Request for Comments (RFC) | What it does |
|---|---|---|
| transport | RFC 4253 | version lines, agree on algorithms, key exchange, server proves itself with its **host key**, then everything is encrypted |
| user authentication | RFC 4252 | the client proves who the user is: `publickey`, `password` or others |
| connection | RFC 4254 | **channels** inside the one connection: a shell, a single command, or a subsystem such as `sftp` |

The key exchange lets both sides agree on session keys that nobody watching can work out. In this
lab, `ssh -v` shows `kex: algorithm: sntrup761x25519-sha512@openssh.com`. That is elliptic-curve
Curve25519 combined with a post-quantum algorithm, so a recording of today's session stays safe
even against a future quantum computer.

The server signs the exchange with its **host key**. Your client compares that key's
**fingerprint**, a short hash such as `SHA256:…`, with the one it saved in `~/.ssh/known_hosts`.
The first connection has nothing to compare against, so the client asks you. That's "trust on first
use", and it's why the first connection is the dangerous one.

For a **public-key** login, the router stores only your public key. The client proves it holds the
matching private key by signing data from this session. An eavesdropper can't replay that signature
into another session, and no secret ever crosses the network. The **Secure Copy Protocol (SCP)** and
the **SSH File Transfer Protocol (SFTP)** are just other channels in the same kind of connection,
so a file copy gets the same keys and checks.

<details class="deeper"><summary>Going deeper: host keys, fingerprints and the hybrid key exchange</summary>

A server usually holds several host keys, one per algorithm (`ssh_host_ed25519_key`,
`ssh_host_ecdsa_key`, `ssh_host_rsa_key`). The client picks a type during the algorithm
negotiation, and which type it prefers depends on the OpenSSH version and the keys it already knows for that host ([ssh_config(5)](https://man.openbsd.org/ssh_config)). The **fingerprint** is the SHA-256 hash of the public key,
written in base64: `SHA256:` followed by 43 characters. `ssh-keygen -lf` prints it for a key file,
which is how you check a router's key from its own shell.

A line in `known_hosts` holds the host's name or address, the key type and the public key itself.
OpenSSH can hash the host names (`HashKnownHosts`), so a stolen file doesn't list every device you
manage.

The key exchange in this lab, `sntrup761x25519-sha512@openssh.com`, runs two exchanges at once and
hashes both results into the session key. One is the classic Curve25519 Diffie-Hellman. The other
is `sntrup761`, a lattice-based method believed to resist quantum computers. An attacker must break
*both*. OpenSSH made it the default in version 9.0 (2022). Version 9.9 added
`mlkem768x25519-sha256`, the same idea with the lattice method the United States National Institute of Standards and Technology
standardized in 2024 as Federal Information Processing Standard (FIPS) 203 ([NIST](https://csrc.nist.gov/pubs/fips/203/final)).

**What the client checks, in order.** The server's signature over the exchange hash proves it holds
the private host key. The `known_hosts` lookup proves that key belongs to the name you typed. Only
both together stop a man in the middle: the first alone proves "someone with *a* key answered".

</details>

### AAA and RADIUS

**Authentication, Authorization and Accounting (AAA)** moves three questions from each router to a
server: who are you, what may you do, what did you do? The router asks; the server decides.

**RADIUS** (RFC 2865) runs over the User Datagram Protocol (UDP): port 1812 for logins and 1813 for
accounting (RFC 2866). Every packet has the same
shape:

<!-- only: srl -->
```figure
type: header
title: RADIUS packet
note: "Layout from RFC 2865 §3."
fields:
  - {name: Code, bytes: 1, about: "Packet type: 1 Access-Request, 2 Access-Accept, 3 Access-Reject"}
  - {name: Identifier, short: Id, bytes: 1, about: "Matches a reply to its request"}
  - {name: Length, bytes: 2, about: "Whole packet in bytes, from 20 to 4096"}
  - {name: Authenticator, bytes: 16, about: "Random in a request; in a reply, a hash proving the server knows the secret"}
  - {name: Attributes, bytes: var, highlight: true, about: "Zero or more attributes, each type, length, value"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: RADIUS packet
note: "Layout from RFC 2865 §3."
fields:
  - {name: Code, bits: 8, highlight: true, about: "1 Access-Request, 2 Access-Accept, 3 Access-Reject"}
  - {name: Identifier, short: ID, bits: 8, about: "Matches a reply to its request"}
  - {name: Length, bits: 16, about: "Whole packet in bytes"}
  - {name: Authenticator, bits: 128, about: "Random in a request; in a reply, an MD5 hash proving the server knows the shared secret"}
  - {name: Attributes, bits: var, about: "User-Name, User-Password and others, each laid out as below"}
```
<!-- /only -->

<!-- only: srl -->
Each attribute inside that last field has its own small header (RFC 2865 §5):

```figure
type: header
title: One RADIUS attribute
note: "Layout from RFC 2865 §5."
fields:
  - {name: Type, bytes: 1, about: "Which attribute: 1 User-Name, 2 User-Password, 26 vendor-specific"}
  - {name: Length, bytes: 1, about: "Whole attribute in bytes, including type and length"}
  - {name: Value, bytes: var, about: "The attribute's data"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: One RADIUS attribute
note: "Layout from RFC 2865 §5."
fields:
  - {name: Type, bits: 8, about: "1 User-Name, 2 User-Password, 4 NAS-IP-Address"}
  - {name: Length, bits: 8, about: "Whole attribute in bytes, Type and Length included"}
  - {name: Value, bits: var, highlight: true, about: "The data; User-Password is hidden with the shared secret"}
```
<!-- /only -->

The Code values you'll meet, and the attributes:

| Code | Packet |
|---|---|
| `1` | Access-Request |
| `2` | Access-Accept |
| `3` | Access-Reject |
| `4` | Accounting-Request |
| `5` | Accounting-Response |
| `11` | Access-Challenge |

Attributes are type, length, value: `User-Name`, `User-Password`, `NAS-IP-Address`, vendor
attributes.

The **shared secret** is never sent. It's mixed into two Message Digest 5 (MD5) hashes (RFC 2865
§3, §5.2):

- `User-Password` is XORed with a hash of the secret and the request's Authenticator, the
  16-byte field in the header above.
- The server's reply carries a hash over the reply and the secret.

Only the password is hidden. The user name and every other attribute are readable on the wire. A reply can carry
**vendor-specific attributes** (type 26, plus the vendor's number) such as Nokia's
<!-- only: srl -->
`Timetra-Profile`, which `r1` reads as the user's role.
<!-- /only -->
<!-- only: frr -->
`Timetra-Profile`, which an SR Linux router reads as the user's role. `r1` doesn't use one: on a
Linux router RADIUS checks the password, and the user's rights come from the account on the router.
<!-- /only -->

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant A as admin
  participant R as r1 (RADIUS client)
  participant N as noc (RADIUS server)
  A->>R: SSH login as bob, password
  R->>N: Access-Request: User-Name bob, User-Password (hidden)
  N->>R: Access-Accept: Timetra-Profile "viewer"
  R->>A: logged in, read-only
  R->>N: Accounting-Request: Start, command, bob
  N->>R: Accounting-Response
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant A as admin
  participant R as r1 (RADIUS client)
  participant N as noc (RADIUS server)
  A->>R: SSH login as bob, password
  R->>N: Access-Request: User-Name bob, User-Password (hidden)
  N->>R: Access-Accept
  R->>A: logged in, with bob's local shell (viewer)
  R->>N: Accounting-Request: Start, session, bob
  N->>R: Accounting-Response
```
<!-- /only -->

<!-- only: srl -->
**Method lists** decide what happens when the server can't help. `[ noc local ]` means "ask noc;
if it doesn't answer, use local accounts". A **reject** is an answer, not silence, and whether it
ends the login is a separate choice: SR Linux's `exit-on-reject`, `false` by default.
<!-- /only -->
<!-- only: frr -->
**Method lists** decide what happens when the server can't help: "ask noc; if it doesn't answer,
use local accounts". A **reject** is an answer, not silence, and whether it ends the login is a
separate choice. On Linux both choices live in the **PAM** stack (`/etc/pam.d/sshd`). It is a
list of modules sshd runs in order, each line saying what the module's answer means for the
login.
<!-- /only -->

<details class="deeper"><summary>Going deeper: hiding the password, retries, and dead servers</summary>

**Hiding the password (RFC 2865 §5.2).** The password is padded to a multiple of 16 bytes. The
router computes MD5(secret + Request Authenticator), 16 bytes, and combines it with the first 16
password bytes by exclusive-or. Each later block uses MD5(secret + the previous hidden block). The
server repeats the same steps to undo it.

If the two sides hold different secrets, nothing says "wrong secret". The server decodes a garbled
password, compares it, and answers Access-Reject. The router, holding a different secret, can't
verify that reply and must silently discard it (RFC 2865 §4.2). So on the router it looks like a
server that never answers. FreeRADIUS logs the failed login.

**Retries.** RADIUS runs over UDP, so the router handles loss itself. After a timeout it resends
the same request (same Identifier, same Authenticator), a few times. Then it tries the next server
in its group, and finally falls back to the next method. So a login while the first server is down
takes roughly *retries × timeout* per dead server before the fallback starts. Some implementations then mark the server **dead** for a
while and skip it, so the next login falls back at once.

**Accounting records** are Accounting-Requests with `Acct-Status-Type` `Start` (1) or `Stop` (2),
plus `Interim-Update` (3) for long sessions. Each carries `User-Name`, `NAS-IP-Address` (which
router), `Acct-Session-Id` (to pair a Start with its Stop) and, in a Stop, `Acct-Session-Time`. The
server answers each record it has stored with an Accounting-Response, and the client is expected to retry until it gets one (RFC 2866 §4).

</details>

### NTP in one exchange

NTP (RFC 5905) runs over UDP port 123. Each request and reply carries the same 48-byte header. The
parts that matter here:

<!-- only: srl -->
```figure
type: header
title: NTP header, 48 bytes
note: "Layout from RFC 5905 §7.3."
fields:
  - {name: Leap indicator, short: LI, bits: 2, about: "Warns of a leap second at the end of the day"}
  - {name: Version, short: VN, bits: 3, about: "NTP version number"}
  - {name: Mode, bits: 3, highlight: true, about: "3 client, 4 server"}
  - {name: Stratum, bits: 8, highlight: true, about: "Distance from a reference clock"}
  - {name: Poll, bits: 8, about: "Time between requests, as a power of two seconds"}
  - {name: Precision, bits: 8, about: "Clock resolution, as a power of two seconds"}
  - {name: Root delay, bits: 32, about: "Round-trip delay to the reference clock"}
  - {name: Root dispersion, bits: 32, about: "Worst-case error relative to the reference clock"}
  - {name: Reference ID, bits: 32, about: "Which clock or server this one follows"}
  - {name: Reference timestamp, bits: 64, about: "When this clock was last set"}
  - {name: Origin timestamp, bits: 64, highlight: true, about: "t1: when the client sent the request"}
  - {name: Receive timestamp, bits: 64, about: "t2: when the server received it"}
  - {name: Transmit timestamp, bits: 64, about: "t3: when the server sent the reply"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: NTP header, 48 bytes
note: "Layout from RFC 5905 §7.3."
fields:
  - {name: Leap Indicator, short: LI, bits: 2, about: "Warns of a leap second; 3 means the clock is not synchronized"}
  - {name: Version Number, short: VN, bits: 3, value: 4, about: "NTP version 4"}
  - {name: Mode, bits: 3, highlight: true, about: "3 client request, 4 server reply"}
  - {name: Stratum, bits: 8, highlight: true, about: "Distance from a reference clock: 1 is attached to one, 16 unsynchronized"}
  - {name: Poll, bits: 8, about: "Seconds between polls, as a power of 2"}
  - {name: Precision, bits: 8, about: "The clock's precision, as a power of 2 seconds"}
  - {name: Root Delay, bits: 32, about: "Round-trip time to the reference clock"}
  - {name: Root Dispersion, bits: 32, about: "Error bound to the reference clock"}
  - {name: Reference ID, short: Ref ID, bits: 32, about: "Which clock this one follows"}
  - {name: Reference Timestamp, bits: 64, about: "When the clock was last set"}
  - {name: Origin Timestamp, bits: 64, about: "Client's send time, echoed back by the server"}
  - {name: Receive Timestamp, bits: 64, about: "When the server got the request"}
  - {name: Transmit Timestamp, bits: 64, about: "When the packet left its sender"}
```
<!-- /only -->

| Field | Meaning |
|---|---|
| mode | `3` client, `4` server |
| stratum | the sender's distance from a reference clock: `1` has one attached, each hop adds one, `16` means "not synchronized" |
| poll | how often the client asks, as a power of two seconds: RFC 5905 suggests default limits of `6` (64 s) and `10` (1,024 s) |
| origin, receive, transmit timestamps | t1, t2 and t3 from Part 4; the client notes t4 itself |

From the four timestamps the client works out the round-trip delay and the offset. It assumes the
path takes as long each way. It keeps several samples per server, prefers the ones with the
smallest delay, and only then calls itself synchronized. It then **slews** the clock rather than
jumping: it runs the clock slightly fast or slow until it catches up.
chrony can instead **step** a big error once, during its first few updates (makestep, [chrony.conf](https://chrony-project.org/doc/4.5/chrony.conf.html)).

<details class="deeper"><summary>Going deeper: how chrony decides it's synchronized</summary>

chrony keeps a **reach** register for each server: an 8-bit history of the last eight polls, shown
in octal by `chronyc sources`. Each poll shifts it left one bit and sets the new bit to 1 if an
answer came back. `1` means one answer so far, `377` means the last eight polls were all answered,
and `376` means the latest one was lost. A source isn't eligible for selection until it has a few
samples; `iburst`, a quick burst of requests at the start, fills them in seconds (Part 4 uses it).

`chronyc sources` marks each server in its first column:

| Mark | Meaning |
|---|---|
| `*` | the source the clock follows |
| `+` | acceptable, combined with it |
| `-` | acceptable but not combined |
| `?` | unreachable, or too few samples |
| `x` | a falseticker that disagrees with the others |
| `~` | too variable |

The "last sample" column gives the offset just measured and its error bound (`+/-`). That bound is
the root distance: roughly half the round-trip delay plus the server's own error. A large `+/-`
with a small offset means "probably right, but I can't be sure".

</details>

<!-- only: srl -->
When you read `info from state / system ntp` on `r1`, `synchronized` names the server it follows,
and the `stratum`, `jitter`, `offset` and `poll-interval` inside `server 192.168.2.10` describe
that **server**, as `r1` sees it: `stratum 8` is noc's. `r1` itself is one more, stratum 9.
<!-- /only -->
<!-- only: frr -->
When you read `chronyc -n sources` on `r1`, each line describes a **server** as `r1` sees it: its
`Stratum` (8 for noc), the `Poll` exponent, `Reach` (the last eight polls as an octal bit mask,
`377` when all answered) and the latest offset. `chronyc -n tracking` describes `r1` itself: the
`Reference ID` it follows and its own stratum, one more than noc's, 9.
<!-- /only -->

## Part 1 — Logging in with SSH

### The problem

Telnet (RFC 854), an older remote-login protocol, sends every keystroke as plain text, password included, which is why SSH was written to replace it (RFC 4251 §4.1).
Anyone who can capture a packet on the path, a compromised switch or a shared Wi-Fi network, reads
it. Telnet also has no way to prove that the box answering is really your router.

**SSH** fixes both (RFC 4251 §1). It encrypts the whole session, and it proves identities in both
directions:

- **The server proves itself** with a **host key**. The first time you connect, your SSH client
  shows the key's fingerprint and remembers it in `~/.ssh/known_hosts`. Next time, a different key
  means someone may be in the middle, and the client refuses.
- **You prove yourself** with a password, or better, with your own **key pair**. Your private key
  stays on your laptop; the router holds only your public key. The client signs a challenge with
  the private key, and the router checks the signature (RFC 4252 §7).

It's like a building with a guard who checks your badge, and a badge reader you can check too:
both sides show proof before anyone talks.

SSH was written in the mid-1990s to replace Telnet and its relatives (see Introduction).

```mermaid
sequenceDiagram
  participant A as admin
  participant R as r1
  A->>R: hello, SSH-2.0
  R->>A: hello, SSH-2.0
  A->>R: key exchange
  R->>A: key exchange, signed with host key
  Note over A,R: everything after this is encrypted
  A->>R: I'm alex, signed with my key
  R->>A: accepted
```

<!-- only: srl -->
### Where SR Linux listens
<!-- /only -->
<!-- only: frr -->
### Where r1 listens
<!-- /only -->

<!-- only: srl -->
SR Linux runs a separate SSH server per **network instance**, its word for a routing table. Out of
the box it listens only in `mgmt`, the management network. To manage `r1` from `admin`, you'll add
one in `default`, the instance that holds e1-1. Try it first:
<!-- /only -->
<!-- only: frr -->
`r1` runs OpenSSH's server, `sshd`, and it listens only on the addresses its configuration names.
Out of the box that's eth0's, the management network. Look:

```bash on:r1
cat /etc/ssh/sshd_config
netstat -tln | grep :22
```

`ListenAddress` names eth0's address only, and `netstat` agrees: one listener, on `172.20.20.x`.
To manage `r1` from `admin`, it must also listen on eth1's `192.168.1.1`. Try it first:
<!-- /only -->

```bash on:admin
ssh -o ConnectTimeout=3 alex@192.168.1.1
```

Nothing is listening on 192.168.1.1, so the connection is refused.

<!-- only: srl -->
```show
title: Knocking where nobody listens
text: "Simulated, before Task 1. admin opens TCP port 22 on r1's e1-1 address, where no SSH server runs yet."
simulate:
  - caption: "admin sends a SYN to 192.168.1.1, TCP port 22. It arrives on r1's ingress interface e1-1, in the default network instance."
    send:
      - path: [admin, r1]
        label: "SYN dst port 22"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 192.168.1.10, Destination IP: 192.168.1.1, Dest port: "22"}
        tag: [Destination IP, Dest port]
  - caption: "r1's only SSH server listens in mgmt, a different network instance. Nothing in default owns port 22, so r1 answers with a reset (RST): connection refused."
    send:
      - path: [r1, admin]
        label: "RST"
        color: "#c92a2a"
        pdu: {proto: TCP RST, Source IP: 192.168.1.1, Destination IP: 192.168.1.10, Source port: "22"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Knocking where nobody listens
text: "Simulated, before Task 1. admin opens TCP port 22 on r1's eth1 address, where no SSH server runs yet."
simulate:
  - caption: "admin sends a SYN to 192.168.1.1, TCP port 22. It arrives on r1's ingress interface eth1."
    send:
      - path: [admin, r1]
        label: "SYN dst port 22"
        color: "#e8590c"
        pdu: {proto: TCP SYN, Source IP: 192.168.1.10, Destination IP: 192.168.1.1, Dest port: "22"}
        tag: [Destination IP, Dest port]
  - caption: "r1's sshd listens only on eth0's address (ListenAddress). Nothing owns port 22 on 192.168.1.1, so r1 answers with a reset (RST): connection refused."
    send:
      - path: [r1, admin]
        label: "RST"
        color: "#c92a2a"
        pdu: {proto: TCP RST, Source IP: 192.168.1.1, Destination IP: 192.168.1.10, Source port: "22"}
```
<!-- /only -->

<!-- only: srl -->
```show
title: An SSH login on the wire
text: "Live on r1 e1-1. Only the two version lines at the start are readable; everything after is encrypted."
live:
  link: r1:e1-1
  filter: tcp port 22
  label: SSH
```
<!-- /only -->
<!-- only: frr -->
```show
title: An SSH login on the wire
text: "Live on r1 eth1. Only the two version lines at the start are readable; everything after is encrypted."
live:
  link: r1:eth1
  filter: tcp port 22
  label: SSH
```
<!-- /only -->

**Predict:** after Task 1, you'll connect for the first time. What will `ssh` ask you before it
asks for anything else?

<!-- only: srl -->
**Task 1.** On `r1`, start an SSH server in the `default` network instance, and create user `alex`
with the public key from `admin`. Get the key first:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r1`, create user `alex` with the public key from `admin`, and make `sshd` listen on
`192.168.1.1` too. alex's login shell is `vtysh`, FRR's command line, so his session opens at the
router prompt; membership of the `frrvty` group lets vtysh talk to FRR, and of `frr` lets him save
the configuration. Get the key first:
<!-- /only -->

```bash on:admin
cat /root/.ssh/id_ed25519.pub
```

<!-- only: srl -->
Then paste it into the `ssh-key` line:
<!-- /only -->
<!-- only: frr -->
Then paste it into the `authorized_keys` line. `kill -HUP` makes `sshd` reread its configuration
without dropping anyone already logged in:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / system ssh-server lab admin-state enable
set / system ssh-server lab network-instance default
set / system aaa authentication user alex superuser true
set / system aaa authentication user alex ssh-key [ "<paste the ssh-ed25519 line here>" ]
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
adduser -D -s /usr/bin/vtysh alex
addgroup alex frrvty
addgroup alex frr
mkdir -p /home/alex/.ssh
echo '<paste the ssh-ed25519 line here>' > /home/alex/.ssh/authorized_keys
chown -R alex:alex /home/alex/.ssh
chmod 700 /home/alex/.ssh
chmod 600 /home/alex/.ssh/authorized_keys
sed -i '1a ListenAddress 192.168.1.1' /etc/ssh/sshd_config
kill -HUP "$(cat /run/sshd.pid)"
netstat -tln | grep :22
```
<!-- /only -->

Log in with the card "An SSH login on the wire" (above) active:

```bash on:admin
ssh alex@192.168.1.1
```

```vendors
ios-xe:
  cmd: |
    ip ssh version 2
    username alex privilege 15
    ip ssh pubkey-chain
     username alex
      key-string
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/sec-vpn/b-security-vpn/m_sec-secure-shell-v2-0.html
```

### What happened

`ssh` first showed `r1`'s host key fingerprint and asked whether to trust it. Compare it with the
<!-- only: srl -->
key on the router itself (in `r1`'s Linux shell):
<!-- /only -->
<!-- only: frr -->
key on the router itself:
<!-- /only -->

```bash on:r1
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

The two `SHA256:` strings match, so you're talking to `r1`. On a real network you'd check this
against a list your team keeps, because the first connection is the one an attacker could
<!-- only: srl -->
intercept. Then `r1` accepted alex's key without a password. In the capture, only the first two
<!-- /only -->
<!-- only: frr -->
intercept. Then `r1` accepted alex's key without a password, and the session opened in `vtysh`:
`show version` answers with FRR's version, as any router's command-line interface (CLI) would. `adduser -D` gave alex no
password at all, so a key is the only way in. In the capture, only the first two
<!-- /only -->
packets with data are readable, `SSH-2.0-OpenSSH_…` from each side; the rest is ciphertext.

<!-- only: srl -->
```show
title: alex's first login, step by step
text: "After Task 1: ssh -v from admin to r1 as alex, in a run of this lab. The two proofs: r1's host key, then alex's key pair."
simplifies: "ssh -v's debug lines trimmed to the ones that name a step; fingerprints cut to their first characters in the table. The key exchange's own messages are left out."
scene:
  - type: ladder
    from: "services-device-management, ssh -v (OpenSSH 9.7) on admin to r1 (OpenSSH 9.2p1)"
    parties: [{admin: "admin (alex)"}, {r1: "r1 (SSH server)"}]
  - type: table
    from: "services-device-management, ssh-keygen -lf on r1 and on admin's known_hosts"
tables:
  "admin: known_hosts":
    columns: [host, key, fingerprint]
    rows: []
simulate:
  - caption: "Both sides say which software they run, in clear text: admin OpenSSH_9.7, r1 OpenSSH_9.2p1 Debian. That is all someone on the cable can read."
    send:
      - {from: admin, to: r1, label: "hello: SSH-2.0-OpenSSH_9.7"}
      - {from: r1, to: admin, label: "hello: SSH-2.0-OpenSSH_9.2p1", at: 0.6}
  - caption: "They agree on a key exchange (sntrup761x25519-sha512) and r1 proves who it is with its host key, ssh-ed25519. The key is new to admin, so ssh adds it to known_hosts. The fingerprint matches ssh-keygen -lf on r1."
    send: [{from: r1, to: admin, label: "here is my host key (ssh-ed25519)", pdu: {proto: SSH key exchange reply, Host key: ssh-ed25519, Fingerprint: "SHA256:MaVgo6gM3s5K…"}, tag: [Fingerprint]}]
    tables: {"admin: known_hosts": {set: [["192.168.1.1", ssh-ed25519, "SHA256:MaVgo6gM3s5K…"]]}}
    mark: {"admin: known_hosts": {"192.168.1.1": ok}}
  - caption: "Now encrypted. r1 offers publickey, password and keyboard-interactive. admin offers alex's public key, and r1 accepts it ('Server accepts key')."
    send:
      - {from: admin, to: r1, label: "try this key? (publickey)", pdu: {proto: SSH userauth request, User: alex, Method: publickey, Key: "ED25519 SHA256:vr8g6g65…"}, tag: [User, Method]}
      - {from: r1, to: admin, label: "I know that key (accepts key)", at: 0.6}
  - caption: "admin signs this session with the private key, and r1 lets alex in: 'Authenticated to 192.168.1.1 using publickey'. No password was asked."
    send:
      - {from: admin, to: r1, label: "signed with the private key"}
      - {from: r1, to: admin, label: "welcome, alex (success)", at: 0.6}
    mark: {admin: {text: "key login ok", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: alex's first login, step by step
text: "Simulated, after Task 1. The two proofs: r1's host key, then alex's key pair."
tables:
  "admin: known_hosts":
    columns: [host, fingerprint]
    rows: []
simulate:
  - caption: "Both sides send a version line in clear text. That's all an eavesdropper on eth1 can read."
    send:
      - path: [admin, r1]
        label: "SSH-2.0-OpenSSH"
        color: "#1c7ed6"
        pdu: {proto: SSH version line, Source IP: 192.168.1.10, Destination IP: 192.168.1.1, Dest port: "22", Text: SSH-2.0-OpenSSH_…}
        tag: [Text]
      - {path: [r1, admin], label: "SSH-2.0-OpenSSH", color: "#1c7ed6", at: 0.8}
  - caption: "Key exchange. r1 signs its half with its host key. The key is new to admin, so ssh shows the fingerprint and asks; you compare it with ssh-keygen -lf on r1 and say yes."
    send:
      - path: [r1, admin]
        label: "KEX reply (signed)"
        color: "#1c7ed6"
        pdu: {proto: SSH key exchange reply, Host key: ssh-ed25519, Fingerprint: "SHA256:… (matches r1)"}
        tag: [Fingerprint]
    tables: {"admin: known_hosts": {set: [["192.168.1.1", "SHA256:… (r1's key)"]]}}
  - caption: "Now encrypted. alex's laptop signs this session's identifier with the private key; r1 checks it against the public key you pasted. No password is asked."
    send:
      - path: [admin, r1]
        label: "userauth: alex, publickey"
        color: "#2b8a3e"
        pdu: {proto: SSH userauth request, User: alex, Method: publickey, Signature: over this session's ID}
        tag: [User, Method]
      - {path: [r1, admin], label: "success", color: "#2b8a3e", at: 0.8}
  - caption: "Next time, r1 must present the same key. A different one means a rebuilt router or someone in the middle, and ssh refuses."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Before Task 1, ssh to 192.168.1.1 was refused, although r1 runs an SSH server. Why?"
choices:
  - text: "The SSH server listens only in the mgmt network instance, and 192.168.1.1 is in default"
    correct: true
    why: "SR Linux runs an SSH server per network instance; Task 1 adds one in default."
  - text: "alex had no account yet"
    why: "A missing account fails at login, after the connection. This failed before: a TCP reset."
  - text: "An ACL on e1-1 drops port 22"
    why: "A drop would time out silently; a refusal is r1 answering with a reset."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Before Task 1, ssh to 192.168.1.1 was refused, although r1 runs an SSH server. Why?"
choices:
  - text: "sshd listens only on eth0's address, not on 192.168.1.1"
    correct: true
    why: "sshd listens only where ListenAddress says; Task 1 adds 192.168.1.1."
  - text: "alex had no account yet"
    why: "A missing account fails at login, after the connection. This failed before: a TCP reset."
  - text: "An ACL on eth1 drops port 22"
    why: "A drop would time out silently; a refusal is r1 answering with a reset."
```
<!-- /only -->

```quiz
question: "On your first connection, ssh shows r1's fingerprint and asks. Why check it against the router's own key?"
choices:
  - text: "The first connection is the one an attacker in the middle could answer; after that, known_hosts catches a change"
    correct: true
    why: "Trust on first use is only safe if the first key is the real one."
  - text: "Because the fingerprint changes every login"
    why: "It stays the same until r1's host key is regenerated; that's what makes it checkable."
  - text: "Because it contains alex's password"
    why: "A fingerprint is a hash of r1's public host key; it holds no secret."
```

## Part 2 — Copying files safely: SCP and SFTP

### The problem

Engineers copy files to and from routers all the time: a config backup before a change, a
software image, a packet capture. The old tools, Trivial File Transfer Protocol (TFTP) and File
Transfer Protocol (FTP), send in the clear, and TFTP has no login at all (RFC 1350 §1).

**SCP** and **SFTP** run inside an SSH
connection, so a file transfer gets the same encryption and the same key login as Task 1. SCP is a
single copy command; SFTP is an interactive session (`ls`, `get`, `put`). Modern OpenSSH runs `scp`
over the SFTP protocol underneath.

<!-- only: srl -->
SR Linux keeps its saved configuration in `/etc/opt/srlinux/config.json`.
<!-- /only -->
<!-- only: frr -->
FRR keeps its saved configuration in `/etc/frr/frr.conf`, one text file for all its daemons.
<!-- /only -->

**Predict:** will the copy ask for a password?

<!-- only: srl -->
**Task 2.** On `admin`, copy `r1`'s saved configuration to `/root/r1-config.json`.
<!-- /only -->
<!-- only: frr -->
**Task 2.** On `admin`, copy `r1`'s saved configuration to `/root/r1-frr.conf`.
<!-- /only -->

<!-- only: srl -->
```bash on:admin
scp alex@192.168.1.1:/etc/opt/srlinux/config.json /root/r1-config.json
ls -l /root/r1-config.json
```
<!-- /only -->
<!-- only: frr -->
```bash on:admin
scp alex@192.168.1.1:/etc/frr/frr.conf /root/r1-frr.conf
ls -l /root/r1-frr.conf
head -5 /root/r1-frr.conf
```
<!-- /only -->

### What happened

<!-- only: srl -->
No password: SCP used the same key and the same host-key check as your login. The file is r1's
whole configuration as JavaScript Object Notation (JSON). It holds password hashes and the
RADIUS secret you'll add next, which is exactly why it must never cross the network in clear text.
<!-- /only -->
<!-- only: frr -->
No password: SCP used the same key and the same host-key check as your login. And it worked even
though alex's login shell is `vtysh`: `r1`'s `sshd` serves SFTP itself (`Subsystem sftp
internal-sftp`), so a file copy never starts a shell.
<!-- /only -->

<!-- only: srl -->
```show
title: A file copy is just another SSH channel
text: "Simulated. scp opens the same SSH connection as a login, then moves the file through a channel inside it."
simulate:
  - caption: "Same handshake as Task 1: version lines, r1's host key checked against known_hosts, alex's key signature. No password."
    send:
      - {path: [admin, r1], label: "SSH handshake", color: "#1c7ed6"}
      - {path: [r1, admin], label: "host key ✓, auth ✓", color: "#2b8a3e", at: 0.8}
  - caption: "admin opens a channel inside the connection and asks the SFTP subsystem for the file."
    send:
      - path: [admin, r1]
        label: "SFTP open"
        color: "#e8590c"
        pdu: {proto: SFTP OPEN (encrypted), Channel: subsystem sftp, Path: /etc/opt/srlinux/config.json}
        tag: [Path]
  - caption: "The configuration, with its password hashes, crosses encrypted. On e1-1 it looks like any other ciphertext."
    send:
      - {path: [r1, admin], label: "file data (encrypted)", color: "#c2255c"}
```
<!-- /only -->
<!-- only: frr -->
The file is the configuration FRR last **saved**. A change typed in vtysh lives only in the running
configuration until someone runs `write memory`; a backup of the file misses it. So a backup can ask the router instead: `ssh alex@192.168.1.1 "show running-config"` prints the live
one.

A router's files also hold secrets: on `r1`, password hashes sit in `/etc/shadow` and the RADIUS
secret you'll add next in `/etc/pam_radius_auth.conf`, both readable by root only. That's why these
copies must never cross the network in clear text, and why alex can't copy those two.

```show
title: A file copy is just another SSH channel
text: "Simulated. scp opens the same SSH connection as a login, then moves the file through a channel inside it."
simulate:
  - caption: "Same handshake as Task 1: version lines, r1's host key checked against known_hosts, alex's key signature. No password."
    send:
      - {path: [admin, r1], label: "SSH handshake", color: "#1c7ed6"}
      - {path: [r1, admin], label: "host key ✓, auth ✓", color: "#2b8a3e", at: 0.8}
  - caption: "admin opens a channel inside the connection and asks for the SFTP subsystem. sshd serves it itself (internal-sftp), so alex's vtysh shell never starts."
    send:
      - path: [admin, r1]
        label: "SFTP open"
        color: "#e8590c"
        pdu: {proto: SFTP OPEN (encrypted), Channel: subsystem sftp, Path: /etc/frr/frr.conf}
        tag: [Path]
  - caption: "FRR's saved configuration crosses encrypted. On eth1 it looks like any other ciphertext."
    send:
      - {path: [r1, admin], label: "file data (encrypted)", color: "#c2255c"}
```
<!-- /only -->

```quiz
question: "Why didn't scp ask alex for a password?"
choices:
  - text: "It runs inside SSH, so it used the same key login as Task 1"
    correct: true
    why: "SCP and SFTP inherit SSH's encryption, host-key check and key authentication."
  - text: "Because file copies don't need authentication"
    why: "That's TFTP, and it's why TFTP is unsafe. SCP authenticates exactly like a login."
  - text: "Because the file is public"
    why: "It holds password hashes and secrets; that's why it travels encrypted."
```

## Part 3 — Central accounts: AAA and RADIUS

### The problem

Local accounts don't scale. When an engineer leaves, someone must remove them from every router,
and the one router that gets missed is a door left open. A shared `emergency` account is worse:
the log says "emergency did it", which tells you nothing.

**AAA** moves the decisions to one server:

| Question | Name | In this lab |
|---|---|---|
| Who are you? | authentication | noc checks bob's password |
<!-- only: srl -->
| What may you do? | authorization | noc tells r1 bob's role, `viewer` |
| What did you do? | accounting | r1 reports each login and command to noc |
<!-- /only -->
<!-- only: frr -->
| What may you do? | authorization | bob's account on r1 is a `viewer` (on SR Linux, noc would say so) |
| What did you do? | accounting | r1 reports each login session to noc |
<!-- /only -->

### Two protocols for the questions

**RADIUS** (RFC 2865) carries those questions over UDP port 1812, and accounting over port 1813
(RFC 2866). The router is the RADIUS **client**: it sends an
**Access-Request** with the user name and the password, which is hidden with a **shared secret**
both sides know. The server answers **Access-Accept**, with **attributes** such as the user's role,
or **Access-Reject**.

The **Terminal Access Controller Access-Control System Plus (TACACS+)** (RFC 8907) was conceived
as a general AAA protocol, and is now mainly used for device administration. RFC 8907 calls it "widely deployed today to provide Device Administration for
routers" and other devices; it separates the three A's and can approve every single command.

| | RADIUS | TACACS+ |
|---|---|---|
| Transport | UDP 1812 and 1813 | TCP 49 |
| What's hidden | only the password | the whole message body |
| Authorization | sent with the Accept, once | asked separately, per command if you like |
| Origin and main use | first made for dial-in access (RFC 2058) | conceived as a general AAA protocol, now mainly device administration (RFC 8907) |

This lab runs RADIUS, because a free RADIUS server is in the lab image. The ideas are the same.

Both protocols began with dial-up modems, which is where the "Dial-In" in RADIUS's name comes from
(see Introduction).

<!-- only: srl -->
```show
title: bob logs in through RADIUS
text: "Simulated. r1 asks noc before it lets bob in, and reports what he does."
simulate:
  - caption: bob opens an SSH session from admin to r1 (192.168.1.1) and types his password. r1 doesn't check it itself.
    send: [{from: admin, to: r1, label: "SSH login: bob", color: "#e8590c", pdu: {proto: SSH (TCP), Source IP: "192.168.1.10", Destination IP: "192.168.1.1", Dst port: "22", User: bob}, tag: [Dst port, User]}]
  - caption: "Authentication: r1, the RADIUS client, sends an Access-Request to noc on UDP port 1812, with bob's password hidden by the shared secret."
    send: [{from: r1, to: noc, label: "Access-Request", color: "#1c7ed6", pdu: {proto: RADIUS Access-Request, Source IP: "192.168.2.1", Destination IP: "192.168.2.10", Dst port: UDP 1812, User-Name: bob, User-Password: hidden (secret)}, tag: [Dst port, User-Name]}]
  - caption: "Authorization: noc accepts the password and adds an attribute with bob's role, viewer. r1 lets bob in with only that role's rights."
    send:
      - {from: noc, to: r1, label: "Access-Accept · viewer", color: "#2b8a3e", pdu: {proto: RADIUS Access-Accept, Source IP: "192.168.2.10", Destination IP: "192.168.2.1", Role attribute: viewer}, tag: [Role attribute]}
      - {from: r1, to: admin, label: "welcome", color: "#c2255c", at: 1.2}
  - caption: "Accounting: r1 reports the login to noc on UDP port 1813, and later each command bob runs, so the server keeps a record of who did what."
    send: [{from: r1, to: noc, label: "Accounting-Request", color: "#1c7ed6", pdu: {proto: RADIUS Accounting-Request, Destination IP: "192.168.2.10", Dst port: UDP 1813, User-Name: bob, Acct-Status-Type: Start}, tag: [Dst port, Acct-Status-Type]}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: bob logs in through RADIUS
text: "Simulated. r1 asks noc before it lets bob in, and reports what he does."
simulate:
  - caption: bob opens an SSH session from admin to r1 (192.168.1.1) and types his password. r1 doesn't check it itself.
    send: [{from: admin, to: r1, label: "SSH login: bob", color: "#e8590c", pdu: {proto: SSH (TCP), Source IP: "192.168.1.10", Destination IP: "192.168.1.1", Dst port: "22", User: bob}, tag: [Dst port, User]}]
  - caption: "Authentication: r1, the RADIUS client, sends an Access-Request to noc on UDP port 1812, with bob's password hidden by the shared secret."
    send: [{from: r1, to: noc, label: "Access-Request", color: "#1c7ed6", pdu: {proto: RADIUS Access-Request, Source IP: "192.168.2.1", Destination IP: "192.168.2.10", Dst port: UDP 1812, User-Name: bob, User-Password: hidden (secret)}, tag: [Dst port, User-Name]}]
  - caption: "noc accepts the password with an Access-Accept, and r1 lets bob in. What he may do is decided on r1, as you'll see after Task 3."
    send:
      - {from: noc, to: r1, label: "Access-Accept", color: "#2b8a3e", pdu: {proto: RADIUS Access-Accept, Source IP: "192.168.2.10", Destination IP: "192.168.2.1", User-Name: bob}, tag: [User-Name]}
      - {from: r1, to: admin, label: "welcome", color: "#c2255c", at: 1.2}
  - caption: "Accounting: r1 reports the login to noc on UDP port 1813, so the server keeps a record of who logged in and when."
    send: [{from: r1, to: noc, label: "Accounting-Request", color: "#1c7ed6", pdu: {proto: RADIUS Accounting-Request, Destination IP: "192.168.2.10", Dst port: UDP 1813, User-Name: bob, Acct-Status-Type: Start}, tag: [Dst port, Acct-Status-Type]}]
```
<!-- /only -->

### Falling back, but only when it's safe

If `noc` is down, nobody can log in, including the engineer sent to fix it. So `r1` keeps a list
<!-- only: srl -->
of methods, `[ noc local ]`: ask RADIUS first, and use the local accounts if it doesn't answer.
<!-- /only -->
<!-- only: frr -->
of methods: ask RADIUS first, and use the local accounts if it doesn't answer.
<!-- /only -->

<!-- only: srl -->
There's a trap. By default, SR Linux also falls back to local accounts when RADIUS **rejects**
someone (`exit-on-reject false`). Then the shared `emergency` account works every day, from
anywhere, and central accounts protect nothing. `exit-on-reject true` makes a reject final: local
accounts work only while the server is silent.
<!-- /only -->
<!-- only: frr -->
There's a trap. A careless list also falls back to local accounts when RADIUS **rejects** someone.
Then the shared `emergency` account works every day, from anywhere, and central accounts protect
nothing. A reject must be final: local accounts work only while the server is silent.

In PAM that's one line. Each `auth` line names a module and, in brackets, what each of its answers
does: `success=done` (logged in, stop here), `authinfo_unavail=ignore` (the server didn't answer:
carry on to the next line, the local password) and `default=die` (anything else, a reject
included: refuse, stop here). Here is `r1`'s stack today, local accounts only:

```bash on:r1
cat /etc/pam.d/sshd
```
<!-- /only -->

**Predict:** with Task 3 done, `noc` up, and `emergency` typing the correct local password: is
emergency let in?

<!-- only: frr -->
bob also needs an account on `r1`. Linux runs a login as a local user, so even a central user must
exist there; the account has no password of its own (RADIUS checks that), and its login shell sets
his rights. `bob`'s is `vtysh-viewer`, a small wrapper on `r1` that runs `show` commands in vtysh
and refuses anything else: a viewer role.

<!-- /only -->
**Task 3.** On `r1`, send logins to `noc` (secret `lab-radius-secret`), fall back to local accounts
<!-- only: srl -->
only when `noc` doesn't answer, give the RADIUS role `viewer` read-only rights, and send accounting
records for every command.
<!-- /only -->
<!-- only: frr -->
only when `noc` doesn't answer, add `bob` as a viewer, and send an accounting record for every
session.
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / system aaa server-group noc type radius
set / system aaa server-group noc server 192.168.2.10 network-instance default
set / system aaa server-group noc server 192.168.2.10 radius secret-key lab-radius-secret
set / system aaa authorization role viewer services [ cli ]
set / system configuration role viewer rule / action read
set / system aaa authentication authentication-method [ noc local ]
set / system aaa authentication exit-on-reject true
set / system aaa accounting accounting-method [ noc ]
set / system aaa accounting event command record start-stop
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
echo '192.168.2.10 lab-radius-secret 3' > /etc/pam_radius_auth.conf
chmod 600 /etc/pam_radius_auth.conf
adduser -D -s /usr/local/bin/vtysh-viewer bob
addgroup bob frrvty
cat > /etc/pam.d/sshd <<'PAM'
auth     [success=done authinfo_unavail=ignore default=die]  pam_radius_auth.so
auth     required  pam_unix.so
account  required  pam_unix.so
session  required  pam_unix.so
session  optional  pam_radius_auth.so
PAM
cat /etc/pam.d/sshd
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    aaa new-model
    radius server NOC
     address ipv4 192.168.2.10 auth-port 1812 acct-port 1813
     key lab-radius-secret
    aaa authentication login default group radius local
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/sec-vpn/b-security-vpn/m_sec-cfg-radius.html
```

Watch the RADIUS packets on the card below, then log in as bob from a terminal on `admin`
(`ssh bob@192.168.1.1`, password `bob-lab-pass`), or press **bob logs in with his RADIUS password**
in **Tests**.

<!-- only: srl -->
```show
title: RADIUS on the wire
text: "Live on r1 e1-2. Access-Request and Access-Accept or Reject on udp 1812, accounting on 1813."
live:
  link: r1:e1-2
  filter: udp port 1812 or udp port 1813
```
<!-- /only -->
<!-- only: frr -->
```show
title: RADIUS on the wire
text: "Live on r1 eth2. Access-Request and Access-Accept or Reject on udp 1812, accounting on 1813."
live:
  link: r1:eth2
  filter: udp port 1812 or udp port 1813
```
<!-- /only -->

<!-- only: srl -->
In bob's SSH session, look at your session, then try to change something:
<!-- /only -->
<!-- only: frr -->
In bob's SSH session, read something, then try to change something:
<!-- /only -->

<!-- only: srl -->
```text
show system aaa authentication session
enter candidate
set / system name host-name hacked
```
<!-- /only -->
<!-- only: frr -->
```text
show version
configure terminal
```
<!-- /only -->

Look at it from the server's side, with **noc's RADIUS log** and **noc's accounting records** in
**Tests**, or:

```bash on:noc
tail -n 5 /var/log/radius/radius.log
tail -n 30 /var/log/radius/radacct/*/detail-*
```

### What happened

<!-- only: srl -->
`r1` sent bob's login to `noc` and got an Access-Accept carrying `Timetra-Profile = "viewer"`, a
Nokia vendor-specific attribute (the users file on noc sets it). The session table shows bob's
method `noc` and role `viewer`, and the `set` was refused: `No authorization to execute command`.
The accounting file holds one `Start` and one `Stop` record per command, with bob's name, his
address and the exact time. That's the "who did what" the team lacked.
<!-- /only -->
<!-- only: frr -->
`r1` sent bob's password to `noc` and got an Access-Accept (`Login OK: [bob]` in noc's log). His
session opened in the viewer shell: `show version` answered, and `configure terminal` was refused
with `% viewer role: only show commands are allowed`. The accounting file holds a `Start` and a
`Stop` record for the session, with bob's name, his address (`Calling-Station-Id`) and the exact
time. That's the "who logged in when" the team lacked.
<!-- /only -->

<!-- only: srl -->
```show
title: bob's login and his refused command
text: "After Task 3: tcpdump on noc while bob logs in from admin and runs one command, in a run of this lab."
simplifies: "Each RADIUS packet trimmed to its code, id and the attributes that matter; authenticators and the hidden password are left out. The refused set is the output this README prints."
scene:
  type: ladder
  from: "services-device-management, tcpdump 4.99 on noc eth1 and noc's radius.log"
  parties: [{admin: admin}, {r1: r1}, {noc: "noc (RADIUS)"}]
simulate:
  - caption: "bob logs in over SSH with his password. r1 has no local bob, so it asks noc: an Access-Request to UDP port 1812 with his name and the address he came from."
    send:
      - {from: admin, to: r1, label: "SSH login: bob"}
      - {from: r1, to: noc, label: "may bob log in? (Access-Request 0x03)", at: 0.6, pdu: {proto: RADIUS Access-Request, Dest port: "1812", User-Name: bob, Calling-Station: 192.168.1.10}, tag: [User-Name]}
  - caption: "1.3 ms later noc answers Access-Accept with Nokia's vendor attribute (6527): viewer. noc's log: Login OK: [bob]."
    send: [{from: noc, to: r1, label: "yes, as viewer (Access-Accept 0x03)", pdu: {proto: RADIUS Access-Accept, Vendor: "6527", Attribute 4: viewer}, tag: [Attribute 4]}]
    mark: {r1: "bob: method noc, viewer"}
  - caption: "r1 reports bob's command to noc on port 1813: a Start, then a Stop, each with his name, his address and the command itself. noc answers each one."
    send:
      - {from: r1, to: noc, label: "bob ran a command (Accounting Start)", pdu: {proto: RADIUS Accounting-Request, Dest port: "1813", Status: Start, User-Name: bob, Command: show system aaa auth…}, tag: [Status]}
      - {from: noc, to: r1, label: "noted (Accounting-Response)", at: 0.6}
      - {from: r1, to: noc, label: "it finished (Accounting Stop)", at: 1.2}
  - caption: "bob tries set / system name host-name hacked. Role viewer may only read, so r1 itself refuses: No authorization to execute command. noc is not asked."
    send: [{from: admin, to: r1, label: "set host-name", drop: "No authorization"}]
```
<!-- /only -->
<!-- only: frr -->
Two differences from a router operating system (OS) are worth knowing. The role came from `r1`, not from `noc`: an
SR Linux router reads it from the Accept, so one change on the server changes it
everywhere. Cumulus Linux gets close: it maps RADIUS users onto shared local accounts and reads a privilege level from a vendor attribute ([NVIDIA](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-58/System-Configuration/Authentication-Authorization-and-Accounting/RADIUS-AAA/)). And PAM
accounts for sessions, not commands: per-command records are what TACACS+ (or a shell that logs
every command) adds.

```show
title: bob's login and his refused command
text: "Simulated, after Task 3. What r1 and noc say to each other while bob logs in and tries a change."
tables:
  "r1: sessions":
    columns: [user, checked by, shell (role)]
    rows: []
simulate:
  - caption: "bob logs in over SSH with his password. PAM's first auth line, pam_radius_auth, asks noc: an Access-Request to UDP port 1812, password hidden with the shared secret."
    send:
      - {path: [admin, r1], label: "SSH login: bob", color: "#e8590c"}
      - path: [r1, noc]
        label: "Access-Request"
        color: "#1c7ed6"
        at: 0.8
        pdu: {proto: RADIUS Access-Request, Source IP: 192.168.2.1, Destination IP: 192.168.2.10, Dest port: "1812", User-Name: bob, User-Password: (hidden)}
        tag: [User-Name, Dest port]
  - caption: "noc checks the password and answers Access-Accept. success=done: PAM stops there, and bob's session opens in his local account's shell, vtysh-viewer."
    send:
      - path: [noc, r1]
        label: "Access-Accept"
        color: "#2b8a3e"
        pdu: {proto: RADIUS Access-Accept, User-Name: bob, Role attribute: none (role is local)}
        tag: [User-Name]
    tables: {"r1: sessions": {set: [[bob, noc (RADIUS), vtysh-viewer]]}}
  - caption: "bob types configure terminal. The viewer shell on r1 allows only show commands and refuses it."
    send:
      - {path: [admin, r1], label: "configure terminal", color: "#c92a2a", drop: "viewer: show only"}
  - caption: "PAM's session line sends an accounting Start to port 1813, with bob's name, address and time; a Stop follows when he logs out."
    send:
      - path: [r1, noc]
        label: "Accounting-Request"
        color: "#1c7ed6"
        pdu: {proto: RADIUS Accounting-Request, Dest port: "1813", User-Name: bob, Acct-Status-Type: Start, Calling-Station: 192.168.1.10}
        tag: [User-Name, Acct-Status-Type]
```
<!-- /only -->

### What if the RADIUS server dies?

Be the engineer at 3 a.m. Press **emergency logs in with the local password**: refused, because
<!-- only: srl -->
`noc` answered with a reject and `exit-on-reject` made it final. Then stop the RADIUS server and try
<!-- /only -->
<!-- only: frr -->
`noc` answered with a reject (`Login incorrect … [emergency]`: noc doesn't know that account) and
`default=die` made it final. Then stop the RADIUS server and try
<!-- /only -->
again:

```bash on:noc
pkill radiusd
```

<!-- only: srl -->
`emergency` gets in now: `noc` is silent, so `r1` moves on to `local`. It isn't quick. `r1` waits
`timeout` seconds for each try and resends `retransmit-attempts` times (10 s and 3, shown by
`info detail / system aaa server-group noc`). In our runs the login hung for 34 to 48 s before the
local account let it in.
<!-- /only -->
<!-- only: frr -->
`emergency` gets in now: `noc` is silent, `pam_radius` reports `authinfo_unavail`, and PAM moves on
to the local password. It isn't instant: the `3` at the end of the line in `/etc/pam_radius_auth.conf`
is how many seconds `pam_radius` waits before it gives up on a server, and in our run the whole
login took about 7 s. Start the server again with
`radiusd` on `noc` when you're done.
<!-- /only -->

<!-- only: srl -->
Start the server again with `radiusd` on `noc` when you're done. `r1` doesn't notice at once: it
checks a dead server again every `health-check` seconds (30). Until then, bob's RADIUS login is
refused.

```show
title: "emergency at 3 a.m.: reject, then silence"
text: "r1's method list is [ noc local ], with exit-on-reject true. Two logins as emergency from admin in a run of this lab: noc up, then noc stopped."
simplifies: "Times are the run's clocks, to the second; the second Access-Reject (ssh's second method) and r1's later retries are left out."
scene:
  type: ladder
  from: "services-device-management, try-login on admin, tcpdump and radius.log on noc"
  parties: [{admin: admin}, {r1: r1}, {noc: "noc (RADIUS)"}]
simulate:
  - caption: "noc is up. emergency's login goes to noc first; noc has no such user and answers Access-Reject."
    send:
      - {from: admin, to: r1, label: "SSH login: emergency", time: "15:28:12"}
      - {from: r1, to: noc, label: "emergency? (Access-Request)", at: 0.6}
      - {from: noc, to: r1, label: "no such user (Access-Reject)", at: 1.2}
  - caption: "exit-on-reject true makes the reject final: r1 doesn't try its local account, and admin reads Permission denied two seconds later, though the local password is right."
    send: [{from: r1, to: admin, label: "Permission denied", time: "15:28:14"}]
    mark: {r1: {text: "refused", tone: bad}}
  - caption: "pkill radiusd: noc stops answering. The next Access-Request (id 0x09) gets no reply. r1 waits timeout 10 s for each try and resends, retransmit-attempts 3."
    send:
      - {from: admin, to: r1, label: "SSH login: emergency", time: "15:28:18"}
      - {from: r1, to: noc, label: "emergency? (Access-Request 0x09)", at: 0.6, drop: "no answer"}
    mark: {noc: {text: "stopped", tone: muted}, r1: null}
  - caption: "Silence means 'next method': r1 checks its local accounts and lets emergency in. show version comes back 35 seconds after the login started."
    send: [{from: r1, to: admin, label: "logged in locally (show version)", time: "15:28:53"}]
    mark: {r1: {text: "local login ok", tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "emergency at 3 a.m.: reject, then silence"
text: "Simulated. r1's PAM stack: pam_radius_auth with default=die, then the local password."
tables:
  "r1: method list":
    columns: [order, method]
    rows:
      - ["1", noc (RADIUS)]
      - ["2", local accounts]
simulate:
  - caption: "noc is up. emergency's login goes to noc first; noc has no such user and answers Access-Reject."
    send:
      - {path: [admin, r1], label: "login: emergency", color: "#e8590c"}
      - {path: [r1, noc], label: "Access-Request", color: "#1c7ed6", at: 0.8}
      - {path: [noc, r1], label: "Access-Reject", color: "#c92a2a", at: 1.6}
  - caption: "default=die makes the reject final: PAM never reaches the pam_unix line, so emergency is refused although the local password is right."
    ports: {"r1:eth1": {text: refused, tone: bad}}
  - caption: "pkill radiusd: noc stops answering. The next Access-Request gets no reply, and pam_radius reports authinfo_unavail."
    ports: {"r1:eth1": null}
    send:
      - {path: [r1, noc], label: "Access-Request", color: "#1c7ed6", drop: "no answer"}
  - caption: "authinfo_unavail=ignore means 'next line': pam_unix checks the local password and lets emergency in."
    ports: {"r1:eth1": {text: local login ok, tone: ok}}
```
<!-- /only -->

The secret is the weak spot. RADIUS hides the password and signs replies with the shared secret
using MD5. In 2024 researchers showed **BlastRADIUS**, which combines a flaw in the protocol with an
MD5 collision ([blastradius.fail](https://www.blastradius.fail/)):
an attacker in the path can turn an Access-Reject into an Access-Accept.

The fix is a
<!-- only: srl -->
Message-Authenticator attribute in every packet. `noc`'s log warns that `r1` doesn't send one,
which is why its client entry sets `require_message_authenticator = no` explicitly. On a real
<!-- /only -->
<!-- only: frr -->
Message-Authenticator attribute in every packet. `pam_radius` 3.0 adds one to Access-Request packets ([changelog](https://github.com/FreeRADIUS/pam_radius/blob/master/Changelog)), so
`noc`'s client entry for `r1` insists on it (`require_message_authenticator = yes`) and drops any
request without one. On a real
<!-- /only -->
network, run RADIUS over Transport Layer Security (TLS) where both sides
support it; the BlastRADIUS authors warn that separating the network alone may not be enough.

<!-- only: srl -->
```quiz
question: "With exit-on-reject true and noc up, emergency types the correct local password. What happens?"
choices:
  - text: "Refused: noc rejected the user, and the reject is final"
    correct: true
    why: "Local accounts are tried only when noc is silent, not when it says no."
  - text: "Let in: the local password is correct"
    why: "That's what exit-on-reject false would do, and why a shared account would then work every day."
  - text: "Let in, but as viewer"
    why: "Roles come from noc's Accept or the local account; a refused login gets no role at all."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "With Task 3's PAM stack and noc up, emergency types the correct local password. What happens?"
choices:
  - text: "Refused: noc rejected the user, and the reject is final"
    correct: true
    why: "Local accounts are tried only when noc is silent, not when it says no."
  - text: "Let in: the local password is correct"
    why: "That's what a careless stack that ignored rejects would do, and why a shared account would then work every day."
  - text: "Let in, but as viewer"
    why: "Roles come from noc's Accept or the local account; a refused login gets no role at all."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "bob, role viewer, tries set / system name host-name hacked. Who decides it's refused?"
choices:
  - text: "r1, using the role noc sent in the Access-Accept"
    correct: true
    why: "RADIUS sends authorization once, with the Accept. r1 enforces the viewer role locally for every command."
  - text: "noc, asked for each command"
    why: "Per-command approval is TACACS+. RADIUS hands over the role once at login."
  - text: "Nobody: the command runs and is only recorded"
    why: "Accounting records it, but the viewer role's read-only rule refuses it."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "bob, a viewer, types configure terminal and is refused. Where does that role come from on this r1?"
choices:
  - text: "From r1 itself: bob's local account has the login shell vtysh-viewer"
    correct: true
    why: "RADIUS only checked the password here. An SR Linux or Cisco router would read the role from the Access-Accept instead."
  - text: "From an attribute noc sends in the Access-Accept"
    why: "That's how SR Linux (Timetra-Profile) and Cisco do it. pam_radius doesn't read a role."
  - text: "From noc, asked for each command"
    why: "Per-command approval is TACACS+; RADIUS has no per-command question."
```
<!-- /only -->

```quiz
question: "What does the RADIUS shared secret protect in an Access-Request?"
choices:
  - text: "The password, and it lets r1 check that replies came from the real noc"
    correct: true
    why: "Everything else, the user name included, is readable. And MD5 is weak, hence BlastRADIUS and Message-Authenticator."
  - text: "The whole packet, which is encrypted"
    why: "Only User-Password is hidden; TACACS+ hides the body."
  - text: "Nothing; it's only an identifier"
    why: "It hides the password and authenticates replies, though with MD5."
```

<details class="deeper"><summary>Going deeper: designing AAA that fails safely</summary>

**Two or more servers, in different places.** A method list names a *group* of servers; the router
tries them in order. Put them on different sites and power, and reach at least one over the
out-of-band network, so the outage you're fixing can't also take away every server.

**The local account is a break-glass account.** Make it unique per device or rotate it, keep it in
a vault, alert on every use (its login appears in the device's own log), and make a reject final,
so it only ever works while the servers are silent.

**Authorization by role, not by person.** The server returns a role name (here a Nokia attribute);
the router maps the role to permissions. Adding an engineer touches only the server, and changing
what "viewer" may do touches only the routers' role definitions.

**Protect the path.** RADIUS hides only the password, and BlastRADIUS showed a reply can be forged
without the Message-Authenticator attribute. Keep RADIUS on the management network, require
Message-Authenticator on both sides, or move to RADIUS over TLS (RFC 6614). TACACS+ obfuscates the
whole body, but with MD5 as well, so the same advice applies.

</details>

## Part 4 — The right time: NTP

### The problem

The accounting records you just read are only as good as the clock that stamped them. If `r1` is
four minutes slow, bob's command appears after the outage it caused. Certificates, with their
"valid from" dates, fail outright when a clock is far enough off.

The fix is **NTP**. It dates from 1985 (see Introduction), and today's version 4 is RFC 5905.

### How NTP measures

NTP (RFC 5905) asks a server for the time and corrects for the trip. Four timestamps make it
work: the client notes when it sent the request (t1), the server when it received it (t2) and sent
the reply (t3), and the client when the reply arrived (t4).

```mermaid
sequenceDiagram
  participant R as r1
  participant N as noc
  Note over R: t1: request leaves
  R->>N: NTP request
  Note over N: t2: arrives, t3: reply leaves
  N->>R: NTP reply (t1, t2, t3)
  Note over R: t4: reply arrives
```

The round trip is the time away minus the time the server held the packet: delay = (t4 − t1) −
(t3 − t2). The offset assumes both directions take equally long: offset = ((t2 − t1) + (t3 − t4)) /
2 (RFC 5905 §8). For example, with t1 = 100.000, t2 = 100.105, t3 = 100.106 and t4 = 100.011 seconds,
the delay is 0.010 s and the offset is +0.100 s: the client is 100 ms slow.

Servers form layers called **strata**: stratum 1 has its own reference clock, such as a satellite
receiver, stratum 2 asks stratum 1, and so on. `noc` serves its own clock at stratum 8, so `r1`
will be stratum 9.

```show
title: r1 asks noc for the time
text: "Simulated. One NTP exchange between r1 and noc, with the worked example's numbers."
tables:
  "r1: timestamps":
    columns: [stamp, seconds, clock]
    rows: []
simulate:
  - caption: "r1 sends a request to UDP port 123 on noc at t1 = 100.000 by its own clock."
    send:
      - path: [r1, noc]
        label: "NTP request · t1"
        color: "#1c7ed6"
        pdu: {proto: NTP client request, Source IP: 192.168.2.1, Destination IP: 192.168.2.10, Dest port: "123", Transmit (t1): "100.000"}
        tag: [Transmit (t1)]
    tables: {"r1: timestamps": {set: [[t1, "100.000", r1]]}}
  - caption: "noc receives it at t2 = 100.105 and replies at t3 = 100.106 by its clock, at stratum 8."
    send:
      - path: [noc, r1]
        label: "reply · t2, t3"
        color: "#2b8a3e"
        pdu: {proto: NTP server reply, Stratum: "8", Receive (t2): "100.105", Transmit (t3): "100.106"}
        tag: [Stratum, Receive (t2)]
    tables: {"r1: timestamps": {set: [[t2, "100.105", noc], [t3, "100.106", noc]]}}
  - caption: "The reply lands at t4 = 100.011. Delay 0.010 s, offset +0.100 s: r1 is 100 ms slow, and becomes stratum 9 once it believes it."
    tables: {"r1: timestamps": {set: [[t4, "100.011", r1], [result, "delay 10 ms · offset +100 ms", "-"]]}}
```

<!-- only: srl -->
```show
title: One NTP exchange in a real run
text: "tcpdump -vv on noc after Task 4: r1's first request and noc's answer, with the timestamps they carry."
simplifies: "Two packets of the first four, trimmed to stratum and timestamps, shown as UTC to the microsecond. t4, when the answer reaches r1, is only on r1, so it isn't shown."
scene:
  type: ladder
  from: "services-device-management, tcpdump 4.99 -vv on noc eth1 after Task 4"
  parties: [{r1: "r1 (client)"}, {noc: "noc (stratum 8)"}]
simulate:
  - caption: "r1 asks UDP port 123 on noc. Its Transmit field reads 1929-03-30: not r1's clock but a value r1 can recognize, so its real t1 never leaves r1."
    send: [{from: r1, to: noc, label: "what time is it? (client, poll 64 s)", pdu: {proto: NTPv4 client, Dest port: "123", Stratum: 0 (unspecified), Transmit: "1929-03-30T12:01:03Z"}, tag: [Transmit]}]
  - caption: "noc stamps when the request arrived (t2 = 15:29:12.435746) and when its answer left (t3 = .436559), 0.8 ms later, and copies r1's value back as Originator, so r1 can match the answer to its question."
    send: [{from: noc, to: r1, label: "t2 .435746, t3 .436559 (server)", pdu: {proto: NTPv4 server, Stratum: "8", Originator: "1929-03-30T12:01:03Z", Receive (t2): "15:29:12.435746", Transmit (t3): "15:29:12.436559"}, new: [Receive (t2), Transmit (t3)], tag: [Receive (t2), Transmit (t3)]}]
  - caption: "r1 adds its own t1 and t4 and works out the delay and the offset (the formula above). One sample isn't enough to trust; the next requests come two seconds apart (iburst)."
    mark: {r1: {text: "1 sample", tone: info}}
```

<!-- /only -->
One exchange isn't the end. The client asks again every **poll interval**, 64 seconds at first,
and after each answer it nudges its clock a little rather than jumping:

```show
title: One NTP poll
text: "Simulated. The client keeps polling, every 64 s at first, and adjusts its clock slowly."
simulate:
  - caption: "First poll: r1 sends a request to noc's UDP port 123 and gets t2 and t3 back. One sample isn't enough to trust the offset."
    send:
      - {from: r1, to: noc, label: "NTP request · t1", color: "#1c7ed6", pdu: {proto: NTP client request, Source IP: "192.168.2.1", Destination IP: "192.168.2.10", Dest port: "123"}, tag: [Dest port]}
      - {from: noc, to: r1, label: "reply · t2, t3", color: "#2b8a3e", at: 1}
  - caption: "64 seconds later r1 asks again. Each new sample refines its estimate of the delay and the offset."
    send:
      - {from: r1, to: noc, label: "NTP request · t1", color: "#1c7ed6"}
      - {from: noc, to: r1, label: "reply · t2, t3", color: "#2b8a3e", at: 1}
  - caption: "With enough samples r1 believes the offset and slews its clock: it runs slightly fast or slow until the error is gone, with no jump. Polls go on, further apart as the clock settles."
    send:
      - {from: r1, to: noc, label: "NTP request · t1", color: "#1c7ed6"}
      - {from: noc, to: r1, label: "reply · t2, t3", color: "#2b8a3e", at: 1}
```

**Predict:** `iburst` sends a quick burst of requests when the server is first configured. How long
do you think `r1` takes to call itself synchronized?

<!-- only: srl -->
**Task 4.** On `r1`, synchronize the clock to `192.168.2.10`, reached through the `default` network
instance.
<!-- /only -->
<!-- only: frr -->
**Task 4.** On `r1`, synchronize the clock to `192.168.2.10` with chrony, an NTP client for
Linux. `-x` tells it not to set the clock itself (see the implementation notes):
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / system ntp admin-state enable
set / system ntp network-instance default
set / system ntp server 192.168.2.10 iburst true
commit now
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
mkdir -p /etc/chrony
echo 'server 192.168.2.10 iburst' > /etc/chrony/chrony.conf
chronyd -x -f /etc/chrony/chrony.conf
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    ntp server 192.168.2.10
    show ntp associations
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/bsm/configuration/xe-17/bsm-xe-17-book/bsm-ntp.html
```

Watch it with this card, and check the state every few seconds:

<!-- only: srl -->
```show
title: NTP polls on the wire
text: "Live on r1 e1-2. A burst at first, then one poll every minute or so."
live:
  link: r1:e1-2
  filter: udp port 123
  label: NTP
```
<!-- /only -->
<!-- only: frr -->
```show
title: NTP polls on the wire
text: "Live on r1 eth2. A burst at first, then one poll every minute or so."
live:
  link: r1:eth2
  filter: udp port 123
  label: NTP
```
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state / system ntp
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
chronyc -n sources
chronyc -n tracking
```

```text
MS Name/IP address         Stratum Poll Reach LastRx Last sample
===============================================================================
^* 192.168.2.10                  8   6    17     4   -927ns[-5055ns] +/-   10us
Reference ID    : C0A8020A (192.168.2.10)
Stratum         : 9
```

In the `sources` line, `^` means a server and `*` the one chrony has chosen to follow. `Reach 17` is
octal for four answered polls in a row (`377` once eight have answered). The `Last sample` is the
offset, here under a microsecond. In `tracking`, `Reference ID` is noc's address in hexadecimal
(`C0A8020A` is `192.168.2.10`) and `Stratum 9` is `r1`'s own.
<!-- /only -->

```bash on:noc
chronyc -n clients
```

### What happened

<!-- only: srl -->
After about half a minute, `synchronized` changed from `unsynchronized` to `192.168.2.10`. An NTP
<!-- /only -->
<!-- only: frr -->
Within seconds the source line gained its `*`: `r1` follows `192.168.2.10`. An NTP
<!-- /only -->
client won't trust a server after one answer: it wants several samples to estimate the delay and
how much it varies before it believes the offset. `iburst` sends those first samples two seconds
apart instead of a minute apart, so synchronizing takes seconds, not minutes. `chronyc clients` on
`noc` counts r1's requests (so does **noc's NTP clients** in **Tests**).

<!-- only: srl -->
```show
title: Why iburst is fast
text: "The same r1 and noc in two runs of Task 4: with iburst, then with iburst false. The times are when tcpdump on noc saw each request, from the first one."
simplifies: "Only the requests are shown; each got an answer within 1.5 ms. 'synced' is the first time r1's 'info from state / system ntp synchronized' named 192.168.2.10, read every 7 to 13 seconds."
scene:
  type: lanes
  from: "services-device-management, tcpdump on noc eth1 and r1's ntp state, two runs of Task 4"
  lanes: [{fast: "iburst true"}, {slow: "iburst false"}]
  slots: [{q1: request 1}, {q2: request 2}, {q3: request 3}, {q4: request 4}, {sync: synced}]
simulate:
  - caption: "With iburst, r1 sends its first four requests two seconds apart: 0, 2.0, 4.0 and 6.1 s."
    pins: {now: q4}
    mark: {fast.q1: "0 s", fast.q2: "+2.0 s", fast.q3: "+4.0 s", fast.q4: "+6.1 s"}
  - caption: "With enough samples, r1 believes the offset: between 23 and 30 s after the first request it reports synchronized 192.168.2.10."
    pins: {now: sync}
    mark: {fast.sync: {text: "by +30 s", tone: ok}}
  - caption: "Without iburst, r1 asks once per poll interval, 64 s at first: 0, then 65.2 s, then 129.7 s."
    pins: {now: q3}
    mark: {slow.q1: "0 s", slow.q2: "+65.2 s", slow.q3: "+129.7 s"}
  - caption: "It needs about two and a half minutes to report synchronized: between 145 and 160 s after its first request, five times slower."
    pins: {now: sync}
    mark: {slow.sync: {text: "by +160 s", tone: warn}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Why iburst is fast
text: "Simulated. The first samples with and without iburst."
tables:
  "r1: ntp state":
    columns: [item, value]
    rows:
      - [samples, "0"]
      - [synchronized, unsynchronized]
simulate:
  - caption: "Without iburst, r1 sends one request per poll interval, 64 s at first. Several samples before it trusts the offset means several minutes."
    send:
      - {path: [r1, noc], label: "request", color: "#1c7ed6"}
      - {path: [noc, r1], label: "reply", color: "#2b8a3e", at: 0.8}
    tables: {"r1: ntp state": {set: [[samples, "1 (next in 64 s)"]]}}
  - caption: "With iburst, the first requests go about two seconds apart."
    send:
      - {path: [r1, noc], label: "request", color: "#1c7ed6"}
      - {path: [r1, noc], label: "request", color: "#1c7ed6", at: 0.5}
      - {path: [r1, noc], label: "request", color: "#1c7ed6", at: 1.0}
      - {path: [noc, r1], label: "reply", color: "#2b8a3e", at: 0.3}
      - {path: [noc, r1], label: "reply", color: "#2b8a3e", at: 0.8}
      - {path: [noc, r1], label: "reply", color: "#2b8a3e", at: 1.3}
    tables: {"r1: ntp state": {set: [[samples, "several, in seconds"]]}}
  - caption: "With enough samples to estimate the delay and its jitter, r1 believes the offset: chrony marks 192.168.2.10 with * within seconds."
    tables: {"r1: ntp state": {set: [[synchronized, "192.168.2.10"]]}}
```
<!-- /only -->

> **Think about it:** NTP assumes the trip takes as long each way. What happens to the offset when
> the path to the server is congested in one direction only?

```quiz
question: "t1 = 100.000, t2 = 100.105, t3 = 100.106, t4 = 100.011. Which way is r1's clock off?"
choices:
  - text: "r1 is 100 ms slow: offset +0.100 s means the server is ahead"
    correct: true
    why: "((0.105) + (100.106 − 100.011)) ÷ 2 = (0.105 + 0.095) ÷ 2 = 0.100 s."
  - text: "r1 is 100 ms fast"
    why: "A positive offset means the server's clock is ahead, so the client is behind."
  - text: "r1 is 10 ms slow"
    why: "10 ms is the round-trip delay, not the offset."
```

```quiz
question: "Why does r1 not call itself synchronized after the first NTP reply?"
choices:
  - text: "It wants several samples to estimate the delay and its variation before it trusts the offset"
    correct: true
    why: "One sample could have come through a busy, asymmetric queue. iburst gathers those samples in seconds."
  - text: "Because the first reply is always discarded"
    why: "It's kept as a sample; one sample just isn't enough to judge it."
  - text: "Because noc is stratum 8"
    why: "Stratum doesn't delay synchronization; r1 simply becomes stratum 9."
```

```quiz
question: "Why does Part 4 matter for Part 3's accounting records?"
choices:
  - text: "Records are only as good as the clock that stamped them; a slow clock puts bob's command after the outage it caused"
    correct: true
    why: "Logs and accounting from many devices only line up if their clocks agree."
  - text: "RADIUS refuses to work without NTP"
    why: "RADIUS works with a wrong clock; its records are just misleading."
  - text: "NTP encrypts the accounting records"
    why: "NTP only sets the clock; it carries no other data."
```

## Implementation notes

<!-- only: srl -->
- **SSH per network instance.** SR Linux starts an `sshd` for each `system ssh-server` entry
  (`/etc/ssh/sshd_config_lab` for yours). The router's Linux shell has the host keys under
  `/etc/ssh`.
- **RADIUS roles.** SR Linux 25.10 reads the role from the Nokia attribute `Timetra-Profile`
  (vendor 6527, in FreeRADIUS's `dictionary.alcatel.sr`). SR Linux 26.3 replaces it with
  `Timetra-SRL-Auth-User-Role`. Without a known role, the login fails.
- **Fallback.** `exit-on-reject` defaults to `false` on SR Linux, so a RADIUS reject still falls
  through to local accounts ([data model](https://documentation.nokia.com/srlinux/24-3/books/data-model-reference/srl_nokia-system_0.html)). Cisco's `group radius local` uses local only when no server
  answers ([Cisco](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/sec_usr_aaa/configuration/15-sy/sec-usr-aaa-15-sy-book/sec-cfg-authentifcn.html)).
<!-- /only -->
<!-- only: frr -->
- **The pieces on r1.** OpenSSH's `sshd` (the PAM build, `/usr/sbin/sshd.pam`), the `pam_radius`
  module from the FreeRADIUS project, and chrony. The lab starts `sshd` from `r1`'s setup script;
  `/usr/local/bin/vtysh-viewer` is a few lines of shell made for this lab, not an FRR feature.
- **Other systems.** SR Linux runs a separate `sshd` per network instance and reads the RADIUS
  role from Nokia's `Timetra-Profile` attribute; its exit-on-reject (default `false`, per the [data model](https://documentation.nokia.com/srlinux/24-3/books/data-model-reference/srl_nokia-system_0.html)) is the
  `default=die` choice here. Cisco's `aaa authentication login default group radius local` uses
  local accounts only when no server answers ([Cisco](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/sec_usr_aaa/configuration/15-sy/sec-usr-aaa-15-sy-book/sec-cfg-authentifcn.html): later methods "only if the previous method returns an error, not if it fails").
<!-- /only -->
- **Accounting source.** r1's accounting records say `NAS-IP-Address = 172.20.20.x`, its management
<!-- only: srl -->
  address, even though the packets leave by e1-2. Set `source-address` on the server entry to fix
  it on a real router.
<!-- /only -->
<!-- only: frr -->
  address, even though the packets leave by eth2. `pam_radius` takes the first address it finds;
  a real router sets the source address per server.
<!-- /only -->
- **Containers share one clock.** All the lab's nodes run on one Linux kernel, so they already have
<!-- only: srl -->
  the same time; NTP here shows the protocol, not a real correction. `noc` runs `chronyd -x`, which
  never changes the clock. SR Linux runs chrony too (`/etc/mntp.conf`), and against a server with
  the same clock its offset is close to zero.
- **Command accounting.** Router command accounting sends a record for every command typed, so
  records pile up quickly; the server, not the router, is where you search them.
<!-- /only -->
<!-- only: frr -->
  the same time; NTP here shows the protocol, not a real correction. `chronyd -x` never changes
  the clock (a container may not), on `noc` and on `r1`, so the offset stays close to zero.
- **Session, not command, accounting.** PAM's `session` line sends one Start at login and one
  Stop at logout. SR Linux, for one, can also send a record for every command typed ([Nokia](https://documentation.nokia.com/srlinux/25-7/books/config-basics/secur-access.html)), so
  records pile up quickly; the server is where you search them.
<!-- /only -->
- **Traffic** is a few logins, one file copy and NTP polls.

## Summary

- The management plane is the traffic that lets people and tools run the router. Whoever controls
  it controls the router.
- SSH encrypts the whole session and proves both sides: the server with its host key, the user with
  a key pair or a password.
- The first connection is the risky one, because the client has no saved fingerprint to compare.
  You checked it against the key on the router itself.
- SCP and SFTP run as channels inside SSH, so your copy of the configuration got the same
  encryption and the same key login.
<!-- only: srl -->
- Logins now go to a RADIUS server, which checks the password and sends back a role, and a record
  of every command goes back to it. You saw bob get the viewer role and the shared emergency
  account refused.
<!-- /only -->
<!-- only: frr -->
- Logins now go to a RADIUS server, which checks the password, and a record of every session goes
  back to it. You saw bob get his viewer shell and the shared emergency account refused.
<!-- /only -->
- Local accounts should work only while the server is silent. A reject is an answer, and it must
  end the login.
- RADIUS hides only the password, using MD5, so it needs a Message-Authenticator in every packet or
  TLS around it.
- NTP finds the offset from four timestamps and assumes the trip takes as long each way. Your
  router ended one stratum below its server, at stratum 9.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Management plane | What lets people and tools run the router: logins, file copy, accounts, time and logs | Three jobs, three planes |
| In-band and out-of-band | Managing over the networks the router routes, or over a separate network | Three jobs, three planes |
| Host key | The key a server signs the exchange with, to prove its identity | How an SSH connection is built |
| Fingerprint | A short hash of a public key, compared with the saved one | How an SSH connection is built |
| Trust on first use | Accepting a host key the first time, with nothing to compare it with | How an SSH connection is built |
| AAA | Who are you, what may you do, and what did you do, answered by a central server | AAA and RADIUS |
| Shared secret | A value the router and the RADIUS server both hold and never send | AAA and RADIUS |
| Method list | The ordered ways to check a login, and what happens when the server cannot help | AAA and RADIUS |
| Offset | How far the server's clock is ahead of the client's | How NTP measures |
| Stratum | A server's distance from a reference clock | NTP in one exchange |
| Slew and step | Running the clock slightly fast or slow until it is right, or setting it in one jump | NTP in one exchange |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check services-device-management
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check services-device-management-frr
```
<!-- /only -->

## Further consideration

1. Your team uses SSH keys. How do you remove a leaving engineer's key from 500 routers, and what do
   SSH certificates, signed by a team authority, change about that?
2. Where should the RADIUS or TACACS+ servers sit so that a network outage doesn't lock you out of
   the routers you need to fix it, and how many do you need?
3. TACACS+ can authorize every command. What's the cost of asking a server before each one, and
   when is it worth it?
4. An attacker who controls your NTP server can move every clock. What can they break, and how do
   Network Time Security (RFC 8915) or several independent servers help?

## Reference

- [RFC 2865 §5.2](https://www.rfc-editor.org/rfc/rfc2865.html#section-5.2): hiding `User-Password` with the shared secret (Concepts)
- [RFC 6614](https://www.rfc-editor.org/rfc/rfc6614.html): RADIUS over TLS (Part 3)
- [OpenSSH 9.0 release notes](https://www.openssh.com/txt/release-9.0): `sntrup761x25519-sha512` as the default key exchange (Concepts)
- [chronyc sources](https://chrony-project.org/doc/4.5/chronyc.html): the reach register and source state marks (Concepts)
- [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253.html), [RFC 4254](https://www.rfc-editor.org/rfc/rfc4254.html): SSH transport and connection protocols (Concepts)
- [RFC 4251 §1, §4.1 and §9.3.4](https://www.rfc-editor.org/rfc/rfc4251.html#section-4.1): the SSH architecture, older tools like Telnet, host keys and trusting them on first use (Part 1)
- [RFC 4252 §7](https://www.rfc-editor.org/rfc/rfc4252.html#section-7): public key user authentication (Part 1)
- [RFC 2865 §2 and §5](https://www.rfc-editor.org/rfc/rfc2865.html#section-2): RADIUS operation, Access-Request, Accept and Reject, attributes and the shared secret (Part 3)
- [RFC 2866](https://www.rfc-editor.org/rfc/rfc2866.html): RADIUS accounting, Start and Stop records and their attributes (Concepts, Part 3)
- [RFC 8907 Abstract, §1 and §4](https://www.rfc-editor.org/rfc/rfc8907.html#section-4): TACACS+ as widely deployed for device administration of routers, its transport and body obfuscation (Part 3)
- [BlastRADIUS](https://www.blastradius.fail/): the 2024 attack that forges RADIUS replies, and the Message-Authenticator fix (Part 3 and its fold)
- [RFC 5905 §3 and §8](https://www.rfc-editor.org/rfc/rfc5905.html#section-8): NTP strata and the on-wire offset and delay calculation (Part 4)
<!-- only: srl -->
- [SR Linux 25.7 Configuration Basics: Securing access](https://documentation.nokia.com/srlinux/25-7/books/config-basics/secur-access.html): users, roles, server groups, authentication methods and accounting (Parts 1 and 3)
- [Learn SR Linux: User authentication and authorization with RADIUS](https://learn.srlinux.dev/blog/2024/user-authentication-and-authorization-with-radius-on-sr-linux/): the Nokia role attributes and a FreeRADIUS setup (Part 3)
<!-- /only -->
<!-- only: frr -->
- [sshd_config(5)](https://man.openbsd.org/sshd_config): `ListenAddress`, `UsePAM`, `Subsystem sftp internal-sftp` (Parts 1 and 2)
- [pam.conf(5), Linux-PAM](https://man7.org/linux/man-pages/man5/pam.conf.5.html): the `[value=action]` control syntax, `done`, `ignore`, `die` (Part 3)
- [pam_radius](https://github.com/FreeRADIUS/pam_radius): the RADIUS PAM module and `/etc/pam_radius_auth.conf` (Part 3)
<!-- /only -->
- [FreeRADIUS documentation](https://www.freeradius.org/documentation/): clients, the users file and the detail file (Part 3)
<!-- only: srl -->
- [chrony documentation](https://chrony-project.org/documentation.html): `local`, `allow`, `chronyc clients` (Part 4)
<!-- /only -->
<!-- only: frr -->
- [chrony documentation](https://chrony-project.org/documentation.html): `server … iburst`, `local`, `allow`, `chronyc sources`, `tracking` and `clients` (Part 4)
<!-- /only -->
- [RFC 2865 §4.2](https://www.rfc-editor.org/rfc/rfc2865.html#section-4.2): discarding unverifiable replies (Concepts)
- [ssh_config(5)](https://man.openbsd.org/ssh_config): default host-key order (Ed25519 first) and `HashKnownHosts` (Concepts)
- [OpenSSH 9.9 release notes](https://www.openssh.com/txt/release-9.9): `mlkem768x25519-sha256` added (Concepts)
- [RFC 854](https://www.rfc-editor.org/rfc/rfc854.html), [RFC 1350 §1](https://www.rfc-editor.org/rfc/rfc1350.html#section-1): Telnet, and TFTP's lack of user authentication (Part 1, Part 2)
- [RFC 2866 §4](https://www.rfc-editor.org/rfc/rfc2866.html#section-4): Accounting-Request and Accounting-Response, retransmission (Concepts)
- [RFC 5905 §7.3](https://www.rfc-editor.org/rfc/rfc5905.html#section-7.3): the poll field and its suggested default limits (Concepts)
- [NIST FIPS 203](https://csrc.nist.gov/pubs/fips/203/final): ML-KEM, published August 2024 (Concepts)
- [chrony.conf](https://chrony-project.org/doc/4.5/chrony.conf.html): makestep and iburst (Concepts, Part 4)
<!-- only: srl -->
- [SR Linux 24.3 data model, system](https://documentation.nokia.com/srlinux/24-3/books/data-model-reference/srl_nokia-system_0.html): exit-on-reject defaults to false (Part 3)
<!-- /only -->
<!-- only: frr -->
- [SR Linux 24.3 data model, system](https://documentation.nokia.com/srlinux/24-3/books/data-model-reference/srl_nokia-system_0.html): `exit-on-reject` defaults to false (Part 3)
<!-- /only -->
- [Cisco IOS AAA, Configuring Authentication](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/sec_usr_aaa/configuration/15-sy/sec-usr-aaa-15-sy-book/sec-cfg-authentifcn.html): later methods are tried on an error, not on a reject (Part 3)
- Tatu Ylönen, ["SSH: Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/), Sixth Security Symposium, July 1996: SSH as a replacement for rsh, rlogin, rcp, rdist and telnet; thousands of sites in March 1996 (Introduction)
- John Vollbrecht, ["History of the RADIUS Server"](https://www.interlinknetworks.com/app_notes/History_of_RADIUS.htm), Interlink Networks: Merit Network, Merit's 1991 search for dial-in servers, Livingston and the Portmaster (Introduction)
- C. Rigney, A. Rubens, W. Simpson and S. Willens, ["Remote Authentication Dial In User Service (RADIUS)"](https://www.rfc-editor.org/rfc/rfc2058.html), RFC 2058, January 1997, §1: the modem-pool problem (Introduction)
- C. Finseth, ["An Access Control Protocol, Sometimes Called TACACS"](https://www.rfc-editor.org/rfc/rfc1492.html), RFC 1492, July 1993: TACACS on the ARPANET's dial-up access points (Introduction)
- D.L. Mills, ["Network Time Protocol (NTP)"](https://www.rfc-editor.org/rfc/rfc958.html), RFC 958, September 1985: the first NTP specification, evolved from the Time Protocol (Introduction)
<!-- only: frr -->
- [pam_radius changelog](https://github.com/FreeRADIUS/pam_radius/blob/master/Changelog): 3.0.0 adds Message-Authenticator to Access-Request packets (Part 3)
- [NVIDIA, Cumulus Linux RADIUS AAA](https://docs.nvidia.com/networking-ethernet-software/cumulus-linux-58/System-Configuration/Authentication-Authorization-and-Accounting/RADIUS-AAA/): shared mapped accounts and the privilege-level attribute (Part 3)
<!-- /only -->
