# Managing devices safely

## Before you start

Read `services-primer` for the ideas. `basics-dns` helps too: names and addresses come up when you
check who you're talking to.

## Scenario

You've joined a team that runs a few hundred routers. Today engineers reach `r1` only through its
management network, every router has the same shared `emergency` account, and nobody knows whose
change broke what last week. The clocks don't agree either. You'll put `r1` right, one piece at a
time: secure logins, a safe way to copy files off, central accounts with a record of who did what,
and the correct time.

`r1` is an SR Linux router. `noc` is the operations server: it runs FreeRADIUS, a Remote
Authentication Dial-In User Service (RADIUS) server, and chrony, a Network Time Protocol (NTP)
server. `admin` is your laptop.

| Node | Role | Interfaces |
|---|---|---|
| `admin` | engineer's laptop, user `alex` (Secure Shell key in `/root/.ssh`) | eth1 `192.168.1.10/24`, gateway `.1` |
| `r1` | the router you manage (SR Linux) | e1-1 `192.168.1.1/24` → admin; e1-2 `192.168.2.1/24` → noc |
| `noc` | RADIUS (udp 1812 and 1813) and NTP (udp 123) server | eth1 `192.168.2.10/24` |

The test accounts in this lab: `alex` (an SSH key, made for this lab), `bob` with password
`bob-lab-pass` (on the RADIUS server), and the local `emergency` account with password
`emergency-lab-pass`.

## Concepts for this lab

This section covers what the four Parts use: Secure Shell, Authentication, Authorisation and
Accounting (AAA) with RADIUS, and the Network Time Protocol. `services-reading-management-plane` and
`services-reading-network-time` go deeper.

### Three jobs, three planes

A router does three different kinds of work, and engineers call each a **plane**:

| Plane | What it does | Examples |
|---|---|---|
| data plane | forwards the packets users send | everything passing through `r1` |
| control plane | works out where to send them | routing protocols |
| **management plane** | lets people and tools run the router | logins, file copy, central accounts, time, logging |

This lab is all management plane. Its traffic is few packets but high stakes: whoever controls it
controls the router. Many networks keep it on a separate **out-of-band** management network.
SR Linux does the same with its `mgmt` network instance. Reaching the router over the networks it
routes, as you'll do from `admin`, is called **in-band** management.

### How an SSH connection is built

Secure Shell (SSH) is three protocols stacked inside one Transmission Control Protocol (TCP)
connection to port 22:

| Layer | Request for Comments (RFC) | What it does |
|---|---|---|
| transport | RFC 4253 | version lines, agree on algorithms, key exchange, server proves itself with its **host key**, then everything is encrypted |
| user authentication | RFC 4252 | the client proves who the user is: `publickey`, `password` or others |
| connection | RFC 4254 | **channels** inside the one connection: a shell, a single command, or a subsystem such as `sftp` |

The key exchange lets both sides agree on session keys that nobody watching can work out. In this
lab, `ssh -v` shows `kex: algorithm: sntrup761x25519-sha512@openssh.com`: elliptic-curve
Curve25519 combined with a post-quantum algorithm, so a recording of today's session stays safe
even against a future quantum computer. The server signs the exchange with
its host key, and your client compares that key's **fingerprint**, a short hash such as
`SHA256:…`, with the one it saved in `~/.ssh/known_hosts`. The first connection has nothing to
compare against, so the client asks you: that's "trust on first use", and why the first connection
is the dangerous one.

For a **public-key** login, the router stores only your public key. The client proves it holds the
matching private key by signing data from this session, which an eavesdropper can't replay into
another session. No secret ever crosses the network. The **Secure Copy Protocol (SCP)** and the
**SSH File Transfer Protocol (SFTP)** are just other channels
in the same kind of connection, so a file copy gets the same keys and checks.

### AAA and RADIUS

**Authentication, Authorisation and Accounting** (AAA) moves "who are you, what may you do, what
did you do" from each router to a server. The router asks; the server decides.

**RADIUS** (Remote Authentication Dial-In User Service, RFC 2865) runs over the User Datagram
Protocol (UDP), port 1812 for logins and 1813 for accounting (RFC 2866). Every packet has the same
shape:

```figure
type: header
title: RADIUS packet (RFC 2865 §3)
fields:
  - {name: Code, bytes: 1, about: "Packet type: 1 Access-Request, 2 Access-Accept, 3 Access-Reject"}
  - {name: Identifier, short: Id, bytes: 1, about: "Matches a reply to its request"}
  - {name: Length, bytes: 2, about: "Whole packet in bytes, from 20 to 4096"}
  - {name: Authenticator, bytes: 16, about: "Random in a request; in a reply, a hash proving the server knows the secret"}
  - {name: Attributes, bytes: var, highlight: true, about: "Zero or more attributes, each type, length, value"}
```

Each attribute inside that last field has its own small header (RFC 2865 §5):

```figure
type: header
title: One RADIUS attribute (RFC 2865 §5)
fields:
  - {name: Type, bytes: 1, about: "Which attribute: 1 User-Name, 2 User-Password, 26 vendor-specific"}
  - {name: Length, bytes: 1, about: "Whole attribute in bytes, including type and length"}
  - {name: Value, bytes: var, about: "The attribute's data"}
```

| Field | Size | Meaning |
|---|---|---|
| Code | 1 byte | `1` Access-Request, `2` Access-Accept, `3` Access-Reject, `4` Accounting-Request, `5` Accounting-Response, `11` Access-Challenge |
| Identifier | 1 byte | matches a reply to its request |
| Length | 2 bytes | the whole packet |
| Authenticator | 16 bytes | a random value in a request; in a reply, a hash proving the server knows the secret |
| Attributes | the rest | type, length, value: `User-Name`, `User-Password`, `NAS-IP-Address`, vendor attributes |

The **shared secret** is never sent. It's mixed into two Message Digest 5 (MD5) hashes:
`User-Password` is XORed with a hash of the secret and the request's Authenticator, and the server's
reply carries a hash over the reply and the secret (RFC 2865 §3, §5.2). Only the password is
hidden; the user name and every other attribute are readable on the wire. A reply can carry
**vendor-specific attributes** (type 26, plus the vendor's number) such as Nokia's
`Timetra-Profile`, which `r1` reads as the user's role.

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

**Method lists** decide what happens when the server can't help. `[ noc local ]` means "ask noc;
if it doesn't answer, use local accounts". A **reject** is an answer, not silence, and whether it
ends the login is a separate choice: SR Linux's `exit-on-reject`, `false` by default.

### NTP in one exchange

The Network Time Protocol (NTP, RFC 5905) runs over UDP port 123. Each request and reply carries
the same 48-byte header; the parts that matter here:

```figure
type: header
title: NTP header (RFC 5905 §7.3), 48 bytes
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

| Field | Meaning |
|---|---|
| mode | `3` client, `4` server |
| stratum | the sender's distance from a reference clock: `1` has one attached, each hop adds one, `16` means "not synchronised" |
| poll | how often the client asks, as a power of two seconds: `6` is 64 s, up to `10`, 1,024 s |
| origin, receive, transmit timestamps | t1, t2 and t3 from Part 4; the client notes t4 itself |

From the four timestamps the client works out the round-trip delay and the offset, assuming the
path takes as long each way. It keeps several samples per server, prefers ones with the smallest
delay, and only then calls itself synchronised. It then **slews** the clock (runs it slightly fast
or slow until it catches up) rather than jumping, so time never goes backwards under running
programs. A big error at start-up is usually **stepped** once instead.

When you read `info from state / system ntp` on `r1`, `synchronized` names the server it follows,
and the `stratum`, `jitter`, `offset` and `poll-interval` inside `server 192.168.2.10` describe
that **server**, as `r1` sees it: `stratum 8` is noc's. `r1` itself is one more, stratum 9.

## Part 1 — Logging in with SSH

### The problem

The first remote-login protocol, Telnet, sends every keystroke as plain text, password included.
Anyone who can capture a packet on the path, a compromised switch or a shared Wi-Fi network, reads
it. Telnet also has no way to prove that the box answering is really your router.

**Secure Shell (SSH)** fixes both (Request for Comments (RFC) 4251 §1). It encrypts the whole session, and it proves
identities in both directions:

- **The server proves itself** with a **host key**. The first time you connect, your SSH client
  shows the key's fingerprint and remembers it in `~/.ssh/known_hosts`. Next time, a different key
  means someone may be in the middle, and the client refuses.
- **You prove yourself** with a password, or better, with your own **key pair**. Your private key
  stays on your laptop; the router holds only your public key. The client signs a challenge with
  the private key, and the router checks the signature (RFC 4252 §7).

It's like a building with a guard who checks your badge, and a badge reader you can check too:
both sides show proof before anyone talks.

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

### Where SR Linux listens

SR Linux runs a separate SSH server per **network instance**, its word for a routing table. Out of
the box it listens only in `mgmt`, the management network. To manage `r1` from `admin`, you'll add
one in `default`, the instance that holds e1-1. Try it first:

```bash on:admin
ssh -o ConnectTimeout=3 alex@192.168.1.1
```

Nothing is listening on 192.168.1.1, so the connection is refused.

```show
title: An SSH login on the wire
text: "Live on r1 e1-1. Only the two version lines at the start are readable; everything after is encrypted."
live:
  link: r1:e1-1
  filter: tcp port 22
  label: SSH
```

**Predict:** after Task 1, you'll connect for the first time. What will `ssh` ask you before it
asks for anything else?

**Task 1.** On `r1`, start an SSH server in the `default` network instance, and create user `alex`
with the public key from `admin`. Get the key first:

```bash on:admin
cat /root/.ssh/id_ed25519.pub
```

Then paste it into the `ssh-key` line:

```on:r1
enter candidate
set / system ssh-server lab admin-state enable
set / system ssh-server lab network-instance default
set / system aaa authentication user alex superuser true
set / system aaa authentication user alex ssh-key [ "<paste the ssh-ed25519 line here>" ]
commit now
```

Log in with the card above active:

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
key on the router itself (in `r1`'s Linux shell):

```bash on:r1
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

The two `SHA256:` strings match, so you're talking to `r1`. On a real network you'd check this
against a list your team keeps, because the first connection is the one an attacker could
intercept. Then `r1` accepted alex's key without a password. In the capture, only the first two
packets with data are readable, `SSH-2.0-OpenSSH_…` from each side; the rest is ciphertext.

## Part 2 — Copying files safely: SCP and SFTP

### The problem

Engineers copy files to and from routers all the time: a config backup before a change, a
software image, a packet capture. The old tools, Trivial File Transfer Protocol (TFTP) and File
Transfer Protocol (FTP), send in the clear, and TFTP has no login at all.

The **Secure Copy Protocol (SCP)** and the **SSH File Transfer Protocol (SFTP)** run inside an SSH
connection, so a file transfer gets the same encryption and the same key login as Task 1. SCP is a
single copy command; SFTP is an interactive session (`ls`, `get`, `put`). Modern OpenSSH runs `scp`
over the SFTP protocol underneath.

SR Linux keeps its saved configuration in `/etc/opt/srlinux/config.json`.

**Predict:** will the copy ask for a password?

**Task 2.** On `admin`, copy `r1`'s saved configuration to `/root/r1-config.json`.

```bash on:admin
scp alex@192.168.1.1:/etc/opt/srlinux/config.json /root/r1-config.json
ls -l /root/r1-config.json
```

### What happened

No password: SCP used the same key and the same host-key check as your login. The file is r1's
whole configuration as JavaScript Object Notation (JSON). It holds password hashes and the
RADIUS secret you'll add next, which is exactly why it must never cross the network in clear text.

## Part 3 — Central accounts: AAA and RADIUS

### The problem

Local accounts don't scale. When an engineer leaves, someone must remove them from every router,
and the one router that gets missed is a door left open. A shared `emergency` account is worse:
the log says "emergency did it", which tells you nothing.

**Authentication, Authorisation and Accounting (AAA)** moves the decisions to one server:

| Question | Name | In this lab |
|---|---|---|
| Who are you? | authentication | noc checks bob's password |
| What may you do? | authorisation | noc tells r1 bob's role, `viewer` |
| What did you do? | accounting | r1 reports each login and command to noc |

### Two protocols for the questions

**RADIUS** (RFC 2865) carries those questions over the User Datagram Protocol (UDP), port 1812, and
accounting over port 1813 (RFC 2866). The router is the RADIUS **client**: it sends an
**Access-Request** with the user name and the password, which is hidden with a **shared secret**
both sides know. The server answers **Access-Accept**, with **attributes** such as the user's role,
or **Access-Reject**.

The **Terminal Access Controller Access-Control System Plus (TACACS+)** (RFC 8907) was built for
device logins. It's the common choice for routers because it separates the three A's and can
approve every single command.

| | RADIUS | TACACS+ |
|---|---|---|
| Transport | UDP 1812 and 1813 | Transmission Control Protocol (TCP) 49 |
| What's hidden | only the password | the whole message body |
| Authorisation | sent with the Accept, once | asked separately, per command if you like |
| Typical use | Wi-Fi, Virtual Private Network (VPN) and device logins | device logins |

This lab runs RADIUS, because a free RADIUS server is in the lab image. The ideas are the same.

```show
title: bob logs in through RADIUS
text: "Simulated. r1 asks noc before it lets bob in, and reports what he does."
simulate:
  - {from: admin, to: r1, label: "SSH login: bob", color: "#e8590c", at: 0}
  - {from: r1, to: noc, label: "Access-Request", color: "#1c7ed6", at: 1.2}
  - {from: noc, to: r1, label: "Access-Accept · viewer", color: "#2b8a3e", at: 2.4}
  - {from: r1, to: admin, label: "welcome", color: "#c2255c", at: 3.6}
  - {from: r1, to: noc, label: "Accounting-Request", color: "#1c7ed6", at: 4.8}
```

### Falling back, but only when it's safe

If `noc` is down, nobody can log in, including the engineer sent to fix it. So `r1` keeps a list
of methods, `[ noc local ]`: ask RADIUS first, and use the local accounts if it doesn't answer.

There's a trap. By default, SR Linux also falls back to local accounts when RADIUS **rejects**
someone (`exit-on-reject false`). Then the shared `emergency` account works every day, from
anywhere, and central accounts protect nothing. `exit-on-reject true` makes a reject final: local
accounts work only while the server is silent.

**Predict:** with Task 3 done, `noc` up, and `emergency` typing the correct local password: is
emergency let in?

**Task 3.** On `r1`, send logins to `noc` (secret `lab-radius-secret`), fall back to local accounts
only when `noc` doesn't answer, give the RADIUS role `viewer` read-only rights, and send accounting
records for every command.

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

```show
title: RADIUS on the wire
text: "Live on r1 e1-2. Access-Request and Access-Accept or Reject on udp 1812, accounting on 1813."
live:
  link: r1:e1-2
  filter: udp port 1812 or udp port 1813
```

In bob's SSH session, look at your session, then try to change something:

```text
show system aaa authentication session
enter candidate
set / system name host-name hacked
```

Look at it from the server's side, with **noc's RADIUS log** and **noc's accounting records** in
**Tests**, or:

```bash on:noc
tail -n 5 /var/log/radius/radius.log
tail -n 30 /var/log/radius/radacct/*/detail-*
```

### What happened

`r1` sent bob's login to `noc` and got an Access-Accept carrying `Timetra-Profile = "viewer"`, a
Nokia vendor-specific attribute (the users file on noc sets it). The session table shows bob's
method `noc` and role `viewer`, and the `set` was refused: `No authorization to execute command`.
The accounting file holds one `Start` and one `Stop` record per command, with bob's name, his
address and the exact time. That's the "who did what" the team lacked.

### What if the RADIUS server dies?

Be the engineer at 3 a.m. Press **emergency logs in with the local password**: refused, because
`noc` answered with a reject and `exit-on-reject` made it final. Then stop the RADIUS server and try
again:

```bash on:noc
pkill radiusd
```

`emergency` gets in now: `noc` is silent, so `r1` moves on to `local`. Start the server again with
`radiusd` on `noc` when you're done.

The secret is the weak spot. RADIUS hides the password and signs replies with the shared secret
using Message Digest 5 (MD5), a hash function broken for this kind of use. In 2024 researchers showed **BlastRADIUS**:
an attacker in the path can forge an Access-Accept for any user. The fix is a
Message-Authenticator attribute in every packet. `noc`'s log warns that `r1` doesn't send one,
which is why its client entry sets `require_message_authenticator = no` explicitly. On a real
network, run RADIUS over a protected path, or over Transport Layer Security (TLS) where both sides
support it.

## Part 4 — The right time: NTP

### The problem

The accounting records you just read are only as good as the clock that stamped them. If `r1` is
four minutes slow, bob's command appears after the outage it caused. Certificates, with their
"valid from" dates, fail outright when a clock is far enough off.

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
title: One NTP poll
text: "Simulated. The client keeps polling, every 64 s at first, and adjusts its clock slowly."
simulate:
  - {from: r1, to: noc, label: "NTP request · t1", color: "#1c7ed6", at: 0, every: 4, count: 3}
  - {from: noc, to: r1, label: "reply · t2, t3", color: "#2b8a3e", at: 1, every: 4, count: 3}
```

**Predict:** `iburst` sends a quick burst of requests when the server is first configured. How long
do you think `r1` takes to call itself synchronised?

**Task 4.** On `r1`, synchronise the clock to `192.168.2.10`, reached through the `default` network
instance.

```on:r1
enter candidate
set / system ntp admin-state enable
set / system ntp network-instance default
set / system ntp server 192.168.2.10 iburst true
commit now
```

```vendors
ios-xe:
  cmd: |
    ntp server 192.168.2.10
    show ntp associations
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/bsm/configuration/xe-17/bsm-xe-17-book/bsm-ntp.html
```

Watch it with this card, and check the state every few seconds:

```show
title: NTP polls on the wire
text: "Live on r1 e1-2. A burst at first, then one poll every minute or so."
live:
  link: r1:e1-2
  filter: udp port 123
  label: NTP
```

```on:r1
info from state / system ntp
```

```bash on:noc
chronyc -n clients
```

### What happened

After about half a minute, `synchronized` changed from `unsynchronized` to `192.168.2.10`. An NTP
client won't trust a server after one answer: it wants several samples to estimate the delay and
how much it varies before it believes the offset. `iburst` sends those first samples two seconds
apart instead of a minute apart, so synchronising takes seconds, not minutes. `chronyc clients` on
`noc` counts r1's requests.

> **Think about it:** NTP assumes the trip takes as long each way. What happens to the offset when
> the path to the server is congested in one direction only?

## Implementation notes

- **SSH per network instance.** SR Linux starts an `sshd` for each `system ssh-server` entry
  (`/etc/ssh/sshd_config_lab` for yours). The router's Linux shell has the host keys under
  `/etc/ssh`.
- **RADIUS roles.** SR Linux 25.10 reads the role from the Nokia attribute `Timetra-Profile`
  (vendor 6527, in FreeRADIUS's `dictionary.alcatel.sr`). SR Linux 26.3 replaces it with
  `Timetra-SRL-Auth-User-Role`. Without a known role, the login fails.
- **Fallback.** `exit-on-reject` defaults to `false` on SR Linux, so a RADIUS reject still falls
  through to local accounts. Cisco's `group radius local` uses local only when no server
  answers.
- **Accounting source.** r1's accounting records say `NAS-IP-Address = 172.20.20.x`, its management
  address, even though the packets leave by e1-2. Set `source-address` on the server entry to fix
  it on a real router.
- **Containers share one clock.** All the lab's nodes run on one Linux kernel, so they already have
  the same time; NTP here shows the protocol, not a real correction. `noc` runs `chronyd -x`, which
  never changes the clock. SR Linux runs chrony too (`/etc/mntp.conf`), and against a server with
  the same clock its offset is close to zero.
- **Traffic** is a few logins, one file copy and NTP polls.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check services-device-management
```

## Further consideration

1. Your team uses SSH keys. How do you remove a leaving engineer's key from 500 routers, and what do
   SSH certificates, signed by a team authority, change about that?
2. Where should the RADIUS or TACACS+ servers sit so that a network outage doesn't lock you out of
   the routers you need to fix it, and how many do you need?
3. TACACS+ can authorise every command. What's the cost of asking a server before each one, and
   when is it worth it?
4. An attacker who controls your NTP server can move every clock. What can they break, and how do
   Network Time Security (RFC 8915) or several independent servers help?

## Reference

- [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253), [RFC 4254](https://www.rfc-editor.org/rfc/rfc4254): SSH transport and connection protocols (Concepts)
- [RFC 4251 §1 and §9.2](https://www.rfc-editor.org/rfc/rfc4251#section-1): the SSH architecture, host keys and trusting them on first use (Part 1)
- [RFC 4252 §7](https://www.rfc-editor.org/rfc/rfc4252#section-7): public key user authentication (Part 1)
- [RFC 2865 §2 and §5](https://www.rfc-editor.org/rfc/rfc2865#section-2): RADIUS operation, Access-Request, Accept and Reject, attributes and the shared secret (Part 3)
- [RFC 2866](https://www.rfc-editor.org/rfc/rfc2866): RADIUS accounting, Start and Stop records (Part 3)
- [RFC 8907 §1 and §4](https://www.rfc-editor.org/rfc/rfc8907#section-4): TACACS+, its transport and body obfuscation (Part 3)
- [BlastRADIUS](https://www.blastradius.fail/): the 2024 RADIUS forgery attack and the Message-Authenticator fix (Part 3)
- [RFC 5905 §3 and §8](https://www.rfc-editor.org/rfc/rfc5905#section-8): NTP strata and the on-wire offset and delay calculation (Part 4)
- [SR Linux 25.7 Configuration Basics: Securing access](https://documentation.nokia.com/srlinux/25-7/books/config-basics/secur-access.html): users, roles, server groups, authentication methods and accounting (Parts 1 and 3)
- [Learn SR Linux: User authentication and authorization with RADIUS](https://learn.srlinux.dev/blog/2024/user-authentication-and-authorization-with-radius-on-sr-linux/): the Nokia role attributes and a FreeRADIUS setup (Part 3)
- [FreeRADIUS documentation](https://www.freeradius.org/documentation/): clients, the users file and the detail file (Part 3)
- [chrony documentation](https://chrony-project.org/documentation.html): `local`, `allow`, `chronyc clients` (Part 4)
