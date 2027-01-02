# Running routers: secure access, central accounts and monitoring

## Introduction

**What it is.** A network of five hundred routers is run by a handful of people. They log in to fix things, copy
files on and off, need to know who changed what, and want to hear about a failure before the users
do. This lesson covers the protocols behind all of that: the **management plane**. It has no
commands; `services-device-management` and `services-logging-snmp` put it into practice.

**Where it came from.** Each of these protocols began with a problem of its own time. Secure Shell
(SSH) answered passwords sent in clear text, and "What Telnet got wrong", in the Secure Shell
section, tells that story because the rest of the section builds on it. Central accounts, with the
Remote Authentication Dial-In User Service (RADIUS) and the Terminal Access Controller Access-Control
System (TACACS), began with dial-up modems. The Simple Network Management Protocol (SNMP) began as a
stopgap.

**Where RADIUS came from.** The "Dial-In" in its name is a clue to the problem it was built for. John
Vollbrecht, who worked at Merit Network, a nonprofit hosted at the University of Michigan that ran
the NSFnet under contract to the National Science Foundation, recalls that "in 1991, we started a process to select a vendor for dial servers".

He sent a request for information to several vendors, and Livingston's response described a
RADIUS server; Livingston then built a prototype client into its Portmaster dial-in server ([Vollbrecht,
History of RADIUS](https://www.interlinknetworks.com/app_notes/History_of_RADIUS.htm)).

The first Request for Comments (RFC), 2058, came in January 1997 from C. Rigney and S. Willens of Livingston, A. Rubens of
Merit and W. Simpson. Its opening states the problem plainly: managing "dispersed serial line
and modem pools for large numbers of users" is best done with one central database of users
([RFC 2058 §1](https://www.rfc-editor.org/rfc/rfc2058.html#section-1)).
Today's RFC 2865 followed in June 2000.

**An old name, a late standard.** The problem TACACS first solved is the one in this lesson. On the
ARPANET (the Advanced Research Projects Agency Network), dial-up lines led into access points, and "there was a desire
to control who could use the dial up lines". So someone invented TACACS: the access point took a user name
and password, asked a TACACS server, and let the caller in or not by the answer.

That account is
from RFC 1492 (July 1993), by Craig Finseth of the University of Minnesota, who could not get a copy
of the original specification because of copyright issues. His RFC documents "the extended TACACS
protocol use by the Cisco Systems terminal servers" instead ([RFC 1492](https://www.rfc-editor.org/rfc/rfc1492.html)).

TACACS+ itself was defined only by an Internet draft that was "never standardized",
known simply as "The Draft". RFC 8907 (September 2020; T. Dahm, A. Ota, D.C. Medway Gash, D. Carrel
and L. Grant) wrote down the part of it that device administration uses. Its security section says
the protocol has no mechanism "that would meet modern-day requirements" ([RFC 8907 §1 and §10.1](https://www.rfc-editor.org/rfc/rfc8907.html#section-10.1)).

A security upgrade came five years later: RFC 9887 (December 2025) defines a profile for running TACACS+ over
Transport Layer Security (TLS) 1.3, and updates RFC 8907 ([RFC 9887](https://www.rfc-editor.org/rfc/rfc9887.html)).

**Why "simple", and why it was meant to be temporary.** In April 1988 the Internet Activities Board
wrote that the growing Internet "desperately needs tools to apply to the operational management
problems". Its
review committee, chaired by Vinton Cerf, recommended SNMP as the basis for network management "in
the short-term", for a practical reason: "The software is available and in operation". The long term
was meant to belong to a framework from the International Organization for Standardization (ISO),
the Common Management Information Service and Protocol, and the board urged the working group
to keep SNMP simple ([RFC 1052](https://www.rfc-editor.org/rfc/rfc1052.html)).

RFC 1067 specified SNMP in
August 1988, written by Jeffrey Case, Mark Fedor, Martin Schoffstall and James Davin. Its successor, RFC
1157 (May 1990), states the first goal of the design: SNMP "explicitly minimizes
the number and complexity of management functions realized by the management agent itself"
([RFC 1157 §3.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.1)).

**Where this lesson fits.** It follows `services-primer`, which gave the short version of each
service, and the traffic labs `services-nat` and `services-acls`. `services-reading-network-time`
comes next, because logs from many routers only line up when their clocks agree.

## Before you start

- The IP services primer: the ideas behind SSH, central accounts, syslog and SNMP.
- From the Basics and TCP modules: TCP connections, UDP datagrams and ports.

## The management plane

A router's work splits three ways. The **data plane** forwards users' packets. The **control
plane** runs routing protocols to decide where they go. The **management plane** is how people and
tools run the router: logins, configuration, file transfer, accounts, time, logs and counters.

```play
zoom: next
say: >-
  A network of five hundred routers is run by a handful of people, who log in to fix things, copy files on
  and off, need to know who changed what, and want to hear about a failure before the users do. A router's
  work splits three ways. The data plane forwards users' packets. The control plane runs routing protocols,
  to decide where those packets go. And the management plane is how people and tools run the router: logins,
  configuration, file transfer, accounts, time, logs and counters. Management traffic is tiny, but whoever
  controls it controls the router, so networks protect it twice over.
mark: ["management plane: logins, configuration, file transfer, accounts, time, logs and counters", "A router's work", "data plane: forwards users' packets", "control plane: runs routing protocols to decide where they go", "management plane: logins, configuration, file transfer, accounts, time, logs and counters", ~]
```

```mermaid
flowchart LR
  W["A router's work"] --> D["data plane: forwards users' packets"]
  W --> C["control plane: runs routing protocols to decide where they go"]
  W --> M["management plane: logins, configuration, file transfer, accounts, time, logs and counters"]
```

Management traffic is tiny, but whoever controls it controls the router, so networks protect it
twice over:

- **Out-of-band management**: a separate network, which can have its own switches and even its own
  Internet link, that only carries management traffic. If the main network is broken, the way in
  still works. On SR Linux, the `mgmt` network instance is that separate world.
- **In-band management**: reaching the router over the networks it routes. It needs no second network,
  but a routing mistake can lock you out, and every user's packet shares the path with yours.

A network can use out-of-band where it can and in-band as the fallback, and protect both with
filters that only let the operations networks reach the router's services.

<details class="deeper"><summary>Going deeper: management VRFs (Virtual Routing and Forwarding instances) and control-plane protection</summary>

A management network is kept apart inside the router too. The management port lives in its own
routing table, a **VRF** instance. Then a default route learned from the Internet can't pull
management replies out of the wrong interface, and a mistake in the main routing table can't cut
the way in. SR Linux's `mgmt` network instance is exactly this; Cisco calls
it Mgmt-intf ([Cisco, Management Ethernet Interface](https://www.cisco.com/c/en/us/td/docs/routers/asr1000/software/configuration/xe-17/asr1000-sw-config-xe-17/mgmt-ether-asr.html)); Linux uses a VRF device.

Everything addressed to the router itself (logins, routing protocols, pings) is handled by the
router's own processor, which is general-purpose, while forwarding runs in specialized chips. RFC 6192 says the control plane hardware is "more susceptible to being overwhelmed" by a denial-of-service attack ([RFC 6192 §1](https://www.rfc-editor.org/rfc/rfc6192.html#section-1)). A flood of packets *to* the
router can starve the routing protocols and drop sessions. **Control-plane protection** puts a
filter and a rate limit in front of the processor:

- only known management sources may reach Secure Shell (SSH);
- only configured neighbors may reach the Border Gateway Protocol (BGP) port;
- everything else gets a small, policed share.

Cisco calls it Control Plane Policing (CoPP); SR Linux applies a `cpm-filter`; on Linux it's an
nftables chain on the `input` hook.

</details>

```play
show: next
think: 4
wait: 1
say: >-
  Here an engineer in the operations room can reach r2 two ways. The first is in-band management: reaching the
  router over the networks it routes. The engineer's SSH session to r2 travels through r1 and the r1 to r2 link,
  the same path users' traffic takes. But every user's packet shares the path with yours. Now a routing mistake,
  or a fiber cut, takes the r1 to r2 link down. The in-band session dies with it, and so does the way to fix it.
  The management port on r2 is fine. What would have kept the way in open?
card: [0, 1, ~, ~, 2, ~, ~, ~]
mark: [["ops laptop", r2], [r1, r2], ["ops laptop", r1, r2], ~, [r1, r2], ~, r2, ~]
```

```show
title: Two ways in, and why you keep both
text: An engineer in the operations room reaches r2 in-band, through r1, and out-of-band, through a separate management switch. Then the r1–r2 link fails.
simplifies: One router path and one management switch; real out-of-band networks can have their own firewall and Internet link.
stage:
  nodes:
    noc: {at: [40, 130], kind: host, label: ops laptop}
    r1: {at: [260, 60], label: r1}
    r2: {at: [480, 60], label: r2}
    oob: {at: [370, 230], kind: switch, label: mgmt switch}
  links: [noc-r1, {r1-r2: in-band}, noc-oob, {oob-r2: mgmt port}]
simulate:
  - caption: "In-band: the engineer's SSH to r2 travels through r1 and the r1–r2 link, the same path users' traffic takes."
    send:
      - {path: [noc, r1, r2], label: "SSH · in-band", color: "#1c7ed6"}
  - caption: "A routing mistake or a fiber cut takes the r1–r2 link down. The in-band session dies with it, and so does the way to fix it."
    links: {r1:r2: down}
    send:
      - {path: [noc, r1, r2], label: "SSH · in-band", color: "#c92a2a", drop: "link down"}
  - caption: "Out-of-band: the management switch reaches r2's management port on a separate network. The way in still works while the main network is broken."
    send:
      - {path: [noc, oob, r2], label: "SSH · out-of-band", color: "#2b8a3e"}
```

```play
show: Two ways in, and why you keep both
say: >-
  An out-of-band management network. It's a separate network that only carries management traffic, and it can
  have its own switches, and even its own Internet link. Here the management switch reaches r2's management
  port. It doesn't share fate with the paths the router serves, so while the main network is broken, the way in
  still works. On SR Linux, the mgmt network instance is that separate world. A network can use out-of-band
  first, and in-band as the fallback. And it can protect both with filters that only let the operations networks
  reach the router's services.
card: [3, ~, ~, ~, ~, ~, ~]
mark: [mgmt switch, ~, [mgmt switch, r2], r2, [mgmt switch, r2], [r1, mgmt switch], [ops laptop, r2]]
```

```quiz
question: "The core link to a router fails and nobody can reach it, although its management port is fine. What would have kept the way in open?"
choices:
  - text: "An out-of-band management network to that port, separate from the paths the router serves"
    correct: true
    why: "Out-of-band doesn't share fate with the data plane, so a broken network can still be fixed."
  - text: "A faster in-band link"
    why: "Speed doesn't help when the link is down; in-band shares the failure."
  - text: "Running SSH on a different port"
    why: "The port number changes nothing about which path the packets take."
```

```quiz
question: "Which of these is management-plane traffic?"
choices:
  - text: "An engineer copying the router's configuration off with Secure Copy (SCP)"
    correct: true
    why: "Logins, file transfer, accounts, logs and counters are how people and tools run the router."
  - text: "An Open Shortest Path First (OSPF) Hello between two routers"
    why: "That's the control plane: routing protocols deciding where packets go."
  - text: "A user's web page passing through the router"
    why: "That's the data plane: forwarding users' packets."
```

## Secure Shell

### What Telnet got wrong

Telnet's weakness stopped being theoretical in 1995. On a Finnish university network, someone
installed a **password sniffer**, a program that copies traffic as it passes, on a server connected
directly to the backbone. Logins of that time, such as Telnet and rlogin, crossed the network in
clear text, so every one that passed was copied, password and all. When the sniffer was found, it
held thousands of user names and passwords.

```play
show: next
say: >-
  Telnet's weakness stopped being theoretical in 1995. On a Finnish university network, someone installed a
  password sniffer, a program that copies traffic as it passes, on a server connected directly to the
  backbone. Logins of that time, such as Telnet, crossed the network in clear text, so every one that passed
  was copied, password and all. When the sniffer was found, it held thousands of user names and passwords.
  In July 1995, Tatu Ylönen published his answer, Secure Shell: the session is encrypted before anyone types
  a password, so the sniffer's copy is noise. By March 1996, it was in use at thousands of sites, in at least
  50 countries.
card: [{still: 0}, 1, 2, 3, 4, 5]
mark: [(none), [sniffer on a server, "1995", sniffer on the backbone], [user, remote host, sniffer on a server], [when found, thousands of user names and passwords], [July 1995, "SSH published: encrypted from the start"], [March 1996, "thousands of sites, at least 50 countries"]]
```

```show
title: A sniffer on the backbone, 1995
text: A user logs in across a university backbone while a sniffer on a backbone server copies the traffic.
simplifies: One user and one login stand for thousands; the sniffer is drawn as its own host on the backbone.
stage:
  nodes:
    user: {at: [40, 60], kind: host, label: user}
    bb: {at: [300, 60], kind: switch, label: backbone}
    rh: {at: [560, 60], kind: host, label: remote host}
    snif: {at: [300, 220], kind: host, label: sniffer on a server}
  links: [user-bb, bb-rh, bb-snif]
tables:
  "what happened":
    columns: [when, event]
    rows: []
simulate:
  - caption: "1995: someone installs a password sniffer on a server connected directly to the university backbone."
    tables: {"what happened": {set: [["1995", sniffer on the backbone]]}}
  - caption: "A Telnet login crosses the backbone in clear text. The sniffer copies it, password and all."
    send:
      - {path: [user, bb, rh], label: Telnet login, color: "#c92a2a"}
      - {path: [user, bb, snif], label: "copy: readable", color: "#c92a2a", at: 1}
  - caption: "When the sniffer is found, it holds thousands of user names and passwords."
    tables: {"what happened": {set: [[when found, thousands of user names and passwords]]}}
  - caption: "July 1995: Tatu Ylönen publishes Secure Shell. The session is encrypted before the password is typed, so the copy is noise."
    send:
      - {path: [user, bb, rh], label: SSH login, color: "#2b8a3e"}
      - {path: [user, bb, snif], label: "copy: noise", color: "#868e96", at: 1}
    tables: {"what happened": {set: [[July 1995, "SSH published: encrypted from the start"]]}}
  - caption: "By March 1996, SSH is in use at thousands of sites in at least 50 countries, replacing Telnet, rlogin and rsh."
    tables: {"what happened": {set: [[March 1996, "thousands of sites, at least 50 countries"]]}}
```

Tatu Ylönen's answer was a new protocol: **encrypt the whole session and prove the server's
identity before anyone types a password**.

He published Secure Shell (SSH) as free software in
July 1995, as a replacement for Telnet, rlogin, rsh and rcp. By March 1996, his paper
reports, it was in use at thousands of sites in at least 50 countries. The SSH you'll meet below is
its second version, later standardized by the Internet Engineering Task Force (IETF) in RFC 4251
and its companions; the first version is obsolete, and OpenSSH implements only version 2 ([OpenSSH 10.0 notes](https://www.openssh.org/txt/release-10.0)).

```play
zoom: next
say: >-
  Tatu Ylönen's answer was a new protocol: encrypt the whole session, and prove the server's identity, before
  anyone types a password. He published it as free software, as a replacement for Telnet, rlogin, rsh and rcp.
  The SSH you'll meet next is its second version. The first is obsolete.
mark: [["encrypt the whole session", "prove the server's identity", "then the user types a password"], "replaces Telnet, rlogin, rsh and rcp", "SSH version 2: the one OpenSSH implements", "SSH version 1: obsolete"]
```

```mermaid
flowchart LR
  E["encrypt the whole session"] --> P["prove the server's identity"] --> U["then the user types a password"]
  U --> R["replaces Telnet, rlogin, rsh and rcp"]
  R --> V["SSH version 2: the one OpenSSH implements"]
  R --> V1["SSH version 1: obsolete"]
```

```play
show: Telnet versus SSH, seen by someone on the path
say: >-
  Telnet was the original remote login. Here alex logs in to r1 with Telnet, on TCP port 23, while eve copies
  every frame on the shared switch. Telnet sends everything, the password included, in clear text, so eve's
  copy holds the user name and the password, readable. And Telnet can't tell you whether the box that
  answered is really your router. Secure Shell, SSH, fixes both. It runs over TCP, port 22, and opens with
  version lines in clear text. Then both sides list the algorithms they support. In the key exchange, r1
  signs its half with its host key, and both ends now hold the same session keys, which never crossed the
  wire. Everything after is encrypted: the login, the commands, the output. eve's copy is noise.
card: [0, 1, ~, ~, 2, ~, ~, 3, 4, ~]
mark: [[alex's laptop, r1], [alex's laptop, r1, eve (listening)], eve (listening), r1, [alex's laptop, r1], ~, ~, r1, [alex's laptop, r1], eve (listening)]
```

Telnet, the original remote login, sends everything, password included, in clear text. And it
can't tell you whether the box that answered is really your router. **Secure Shell (SSH)** fixes
both. It runs over the Transmission Control Protocol (TCP), port 22 (RFC 4253 §4). It is built in three layers
(Request for Comments (RFC) 4251):

```play
zoom: next
say: >-
  SSH is built in three layers, set out in RFC 4251. The transport layer, RFC 4253, exchanges version lines,
  agrees on algorithms, runs the key exchange, and proves the server's identity. Then it encrypts and protects
  everything. The user authentication layer, RFC 4252, proves who the user is. And the connection layer, RFC
  4254, runs several channels in the one connection: a shell, a single command, file transfer, forwarded
  ports.
mark: [[transport, user authentication, connection], [transport, "4253", "exchange version lines, agree on algorithms, run the key exchange, prove the server's identity, then encrypt and protect everything"], ~, [user authentication, "4252", prove who the user is], [connection, "4254", "run several channels in the one connection: a shell, a single command, file transfer, forwarded ports"]]
```

| Layer | RFC | Job |
|---|---|---|
| transport | 4253 | exchange version lines, agree on algorithms, run the key exchange, prove the server's identity, then encrypt and protect everything |
| user authentication | 4252 | prove who the user is |
| connection | 4254 | run several **channels** in the one connection: a shell, a single command, file transfer, forwarded ports |

```play
zoom: next
say: >-
  Here is one connection, message by message. Both sides first send a version line, in clear text. Then
  each sends KEXINIT: the algorithms it supports. The key exchange follows: the client's half, then the
  server's half, signed with the host key. Both now hold the same session keys, and everything after is
  encrypted. Inside that, the user logs in: user alex, with a public key and a signature, and the server
  answers success. Last, the client opens a channel for a shell.
mark: [[client, server], ["SSH-2.0-OpenSSH_9.2 (version line, clear text)", "SSH-2.0-OpenSSH_9.2"], "KEXINIT: the algorithms I support", ["key exchange, client half", "key exchange, server half, signed with the host key"], "session keys agreed, the rest is encrypted", ["user alex, public key, signature", success], "open a channel: shell"]
```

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
  Note over C,S: session keys agreed, the rest is encrypted
  C->>S: user alex, public key, signature
  S->>C: success
  C->>S: open a channel: shell
```

<details class="deeper"><summary>Going deeper: the key exchange, step by step</summary>

The plain idea: two strangers on a public line agree on a secret that a listener can't work out,
then use it to encrypt everything.

1. **Version lines.** Each side sends `SSH-2.0-<software>` in clear text. A device offering
   `SSH-1.99` (RFC 4253 §5.1) or `SSH-1.5` still speaks the obsolete version 1.
2. **`KEXINIT`.** Each side lists, in order of preference, its key-exchange methods, host-key types,
   ciphers, message-authentication codes and compression methods. For each list, the winner is the
   *client's* first choice that the server also supports (RFC 4253 §7.1). Typical result
   with OpenSSH 9.x: `sntrup761x25519-sha512@openssh.com` (a hybrid that includes the
   curve25519 exchange below) or `curve25519-sha256`, then `ssh-ed25519`,
   `chacha20-poly1305@openssh.com`.
3. **Elliptic-curve Diffie-Hellman (RFC 8731).** Each side picks a random private number and sends
   the matching public value. Each combines its own private number with the other's public value
   and gets the same shared secret *K*. A listener sees both public values but can't compute *K*.
4. **The exchange hash *H*.** Both sides hash everything so far: both version lines, both algorithm lists,
   the server's host key, both public values and *K*. The server signs *H* with its host key; the
   client checks the signature. This is what ties the host key to *this* conversation, so a
   recorded signature can't be replayed into another.
5. **Keys.** The first *H* becomes the **session identifier**. Six keys (an initial vector, an
   encryption key and an integrity key, for each direction) are derived by hashing *K*, *H* and a
   letter A–F.

Keys are renewed during long sessions: OpenSSH re-runs the exchange after an amount of data that
depends on the cipher (around 1 to 4 gigabytes), and you can force it by time. The 2023 **Terrapin**
attack showed that an attacker in the path could delete messages at the very start of the
encrypted stream; the fix, "strict key exchange", resets the sequence numbers after the exchange
and takes effect only if both sides support it (each side announces it in `KEXINIT`; [Terrapin](https://terrapin-attack.com/)).

</details>

```show
title: Telnet versus SSH, seen by someone on the path
text: alex logs in to r1 twice, once with Telnet and once with SSH, while eve copies every frame on the shared switch.
simplifies: The eavesdropper is drawn as a host on the switch; in reality it could be any device on the path, such as a mirrored port.
stage:
  nodes:
    alex: {at: [40, 130], kind: host, label: alex's laptop}
    sw: {at: [260, 130], kind: switch, label: switch}
    r1: {at: [480, 130], label: r1}
    eve: {at: [260, 280], kind: host, label: eve (listening)}
  links: [alex-sw, sw-r1, sw-eve]
simulate:
  - caption: "Telnet (TCP port 23) sends the login as typed. eve's copy contains the user name and the password, readable."
    send:
      - path: [alex, sw, r1]
        label: "Telnet login"
        color: "#c92a2a"
        pdu: {proto: Telnet data, Destination port: "23", Payload: "login: alex / password: (as typed)"}
      - {path: [alex, sw, eve], label: "copy: readable", color: "#c92a2a", at: 0.3}
  - caption: "SSH (TCP port 22) opens with version lines in clear text, then both sides list the algorithms they support (KEXINIT)."
    send:
      - path: [alex, sw, r1]
        label: "version + KEXINIT"
        color: "#1c7ed6"
        pdu: {proto: SSH version line, Destination port: "22", Text: SSH-2.0-OpenSSH_9.7}
      - {path: [r1, sw, alex], label: "version + KEXINIT", color: "#1c7ed6", at: 0.8}
  - caption: "The key exchange: r1 signs its half with its host key. Both ends now hold the same session keys, which never crossed the wire."
    send:
      - path: [r1, sw, alex]
        label: "KEX reply (signed)"
        color: "#1c7ed6"
        pdu: {proto: SSH key exchange reply, Host key: ssh-ed25519, Signature: over the exchange hash}
        tag: [Host key, Signature]
  - caption: "Everything after is encrypted: the user login, the commands, the output. eve's copy is noise."
    send:
      - {path: [alex, sw, r1], label: "encrypted", color: "#2b8a3e"}
      - {path: [alex, sw, eve], label: "copy: noise", color: "#868e96", at: 0.3}
```

### Two proofs

**The server proves itself** with its **host key**. During the key exchange, the server signs the
exchange with that key. The client checks the signature and looks up the key in its list of known
servers (`~/.ssh/known_hosts`). If the key is new, the client shows a **fingerprint**, a short hash
such as `SHA256:…`, and asks. If the key has *changed*, the client refuses loudly: either the
router was rebuilt, or someone is in the middle.

Accepting a new key the first time is called
**trust on first use**, and it's why careful teams check fingerprints against a list, or use SSH
certificates signed by a team authority.

```play
show: next
say: >-
  SSH needs two proofs. First, the server proves itself with its host key: during the key exchange, the
  server signs the exchange with that key. The client checks the signature, and looks up the key in its list
  of known servers, the known hosts file. If the key is new, the client shows a fingerprint, a short hash, and asks.
  Here alex has logged in to r1 before, and today an attacker in the path answers the key exchange itself.
  It doesn't have r1's private host key, so it signs with its own. The signature checks out, but the key
  isn't the one the known hosts file holds for r1. So the client refuses loudly, and sends no password or key login.
  Either the router was rebuilt, or someone is in the middle. Before accepting, alex compares the new
  fingerprint with r1's console or the team's record. A rebuilt router matches; an attacker doesn't.
  Accepting a new key the first time is called trust on first use. That's why careful teams check
  fingerprints against a list, or use SSH certificates signed by a team authority.
card: [0, ~, ~, ~, 1, ~, 2, ~, ~, 3, ~, ~, ~]
mark: [(none), r1, [r1, "SHA256:k3Fq…"], "SHA256:k3Fq…", attacker in path, ~, [key changed!, "SHA256:k3Fq…"], key changed!, [r1, attacker in path], "SHA256:k3Fq…", [r1, attacker in path], (none), ~]
```

```show
title: A changed host key
text: alex has logged in to r1 before, so the laptop's known_hosts holds r1's key. Today someone in the path answers instead.
simplifies: The attacker is drawn as a separate box in the path; in real life it could be a compromised switch or a rogue Address Resolution Protocol (ARP) reply.
stage:
  nodes:
    alex: {at: [40, 220], kind: host, label: alex's laptop}
    mitm: {at: [260, 100], kind: host, label: attacker in path}
    r1: {at: [480, 220], label: r1}
  links: [alex-mitm, mitm-r1]
tables:
  "alex: known_hosts":
    columns: [host, key fingerprint]
    rows:
      - [r1, "SHA256:k3Fq…"]
simulate:
  - caption: "alex connects to r1. The attacker answers the key exchange itself, signing with its own key, because it doesn't have r1's private host key."
    send:
      - {path: [alex, mitm], label: "SSH to r1", color: "#1c7ed6"}
      - path: [mitm, alex]
        label: "KEX reply"
        color: "#c92a2a"
        at: 0.8
        pdu: {proto: SSH key exchange reply, Host key: "SHA256:Zx9w…", Signature: valid for that key}
        tag: [Host key]
  - caption: "The signature checks out, but the key isn't the one known_hosts has for r1. The client refuses loudly and sends no password or key login."
    ports: {alex:mitm: {text: key changed!, tone: bad}}
  - caption: "Before accepting, alex compares the new fingerprint with r1's console or the team's record. A rebuilt router matches; an attacker doesn't."
```

```play
show: next
say: >-
  The second proof: the user proves themselves, with a password or, better, a key pair. The private key
  never leaves the user's laptop; the router stores only the public key. Inside the encrypted session, r1
  lists the ways in it accepts: publickey, password and keyboard-interactive. The laptop tries publickey
  first, and offers its public key, and r1 finds it among alex's keys, and says it would accept it. The
  laptop then signs data that includes this session's unique identifier, with the private key, and r1 checks
  the signature with the stored public key, and welcomes alex. Someone who recorded that signature can't replay
  it: the next session has a different identifier, so the old signature no longer fits. An eavesdropper
  learns nothing reusable, and a stolen router configuration holds no secret that opens other routers.
card: [0, ~, 1, 2, 3, 4, ~]
mark: [[alex's laptop, r1], [alex's laptop, r1], "ways in: publickey, password…", ["try this key? (ED25519)", I know that key], [signed with the private key, "welcome, alex (success)"], signed with the private key, r1]
```

```show
title: Logging in with a key pair
text: "alex's laptop holds the private key; r1 holds only the matching public key. ssh -v from admin to r1 in a run of services-device-management."
simplifies: "ssh -v's debug lines trimmed to the four that name a step; the key's fingerprint is cut to its first characters. The signature itself isn't printed by ssh -v."
scene:
  type: ladder
  from: "services-device-management, ssh -v (OpenSSH 9.7) on admin to r1 (OpenSSH 9.2p1)"
  parties: [{alex: "alex's laptop"}, {r1: r1}]
simulate:
  - caption: "Inside the encrypted session, r1 lists the ways in it accepts: publickey, password, keyboard-interactive. The laptop tries publickey first."
    send: [{from: r1, to: alex, label: "ways in: publickey, password…"}]
  - caption: "The laptop offers the public key (ED25519, SHA256:vr8g6g65…). r1 finds it among alex's keys and says it would accept it."
    send:
      - {from: alex, to: r1, label: "try this key? (ED25519)", pdu: {proto: SSH userauth request, User: alex, Method: publickey, Key: "SHA256:vr8g6g65…"}, tag: [Method]}
      - {from: r1, to: alex, label: "I know that key", at: 0.6}
  - caption: "The laptop signs data that includes this session's unique identifier, with the private key. The key itself never leaves the laptop. r1 checks it with the public key: 'Authenticated … using publickey'."
    send:
      - {from: alex, to: r1, label: "signed with the private key"}
      - {from: r1, to: alex, label: "welcome, alex (success)", at: 0.6}
  - caption: "Someone who recorded that signature can't replay it: the next session has a different identifier, so the old signature no longer fits (RFC 4252 §7)."
```

**The user proves themselves** with a password or, better, a **key pair**. The private key never
leaves the user's laptop; the router stores only the public key. To log in, the client signs data
that includes this session's unique identifier, and the router checks the signature against the
stored public key (RFC 4252 §7). An eavesdropper learns nothing reusable, and a stolen router
configuration holds no secret that opens other routers.

### Files, the safe way

Engineers copy configurations off routers and software images on to them. The old tools are unsafe:

- The **Trivial File Transfer Protocol** (TFTP) runs on User Datagram Protocol (UDP) port 69. It has
  no login or access control (RFC 1350).
- The **File Transfer Protocol** (FTP) sends passwords in clear text (RFC 2577 §5).

The **Secure Copy Protocol** (SCP) and the **SSH File Transfer Protocol** (SFTP) are just channels
inside an SSH connection. So they inherit its encryption, its host-key check and its key login. Since version 9.0, OpenSSH runs `scp` over the
SFTP protocol by default ([OpenSSH 9.0 notes](https://www.openssh.org/txt/release-9.0)).

```play
show: next
say: >-
  Engineers copy configurations off routers, and software images on to them. The old tools are unsafe. The
  Trivial File Transfer Protocol, TFTP, runs on UDP port 69, and has no login at all. Anyone who can reach r1
  can ask for the file, and the file crosses in clear text. The File Transfer Protocol, FTP, on TCP port 21,
  has a login, but sends the password in clear text, so eve's copy holds it. The Secure Copy Protocol, SCP,
  and the SSH File Transfer Protocol, SFTP, are just channels inside an SSH connection, on TCP port 22. So
  they inherit its encryption, its host-key check and its key login, and eve's copy is noise. Current
  OpenSSH runs scp over the SFTP protocol underneath.
card: [0, ~, 1, ~, 2, 3, ~, ~]
mark: [[laptop, r1], ~, r1, r1, eve (listening), [laptop, r1], eve (listening), laptop]
```

<details class="deeper"><summary>Going deeper: keys, agents and certificates on network devices</summary>

A key pair has two files. `id_ed25519` is the private key and stays on the laptop, ideally
encrypted with a passphrase. `id_ed25519.pub` is one line, `ssh-ed25519 AAAAC3Nza… alex@laptop`:
the key type, the public key in base64, and a comment. That line is what you paste into a router's
user configuration. Ed25519 keys are short and fast.

Keys of the older Rivest-Shamir-Adleman
algorithm (key type `ssh-rsa`) should be signed with Secure Hash Algorithm 2 (SHA-2,
`rsa-sha2-256`). The old `ssh-rsa` signature uses SHA-1, and OpenSSH 8.8 and later disable it by
default because SHA-1 is "cryptographically broken" ([OpenSSH 8.8 notes](https://www.openssh.org/txt/release-8.8)).

An **SSH agent** holds decrypted private keys in memory so you type the passphrase once. **Agent
forwarding** lets a router you're logged in to ask your laptop's agent to sign for a *next* hop.
It's convenient and risky: anyone with administrative access on that router can use your agent while
you're connected. `ProxyJump` (jump hosts) gets the same result without exposing the agent.

**SSH certificates** remove trust-on-first-use. A team authority signs each router's host key and
each engineer's user key, with an expiry date. Routers trust the authority's one public key, so
adding an engineer touches no router, and a certificate that expires at 18:00 can't be misused
tomorrow.

</details>

```show
title: Copying a configuration off r1
text: An engineer copies r1's configuration to a laptop three ways, while eve listens on the path.
simplifies: One request and one reply per protocol; real transfers take many packets.
stage:
  nodes:
    eng: {at: [40, 130], kind: host, label: laptop}
    sw: {at: [260, 130], kind: switch, label: switch}
    r1: {at: [480, 130], label: r1}
    eve: {at: [260, 280], kind: host, label: eve (listening)}
  links: [eng-sw, sw-r1, sw-eve]
simulate:
  - caption: "TFTP, UDP port 69: no login at all. Anyone who can reach r1 can ask for the file, and the file crosses in clear text."
    send:
      - path: [eng, sw, r1]
        label: "TFTP read request"
        color: "#c92a2a"
        pdu: {proto: TFTP RRQ, Destination port: "69", File: r1.cfg, Login: none}
      - {path: [r1, sw, eng], label: "file, readable", color: "#c92a2a", at: 0.8}
  - caption: "FTP, TCP port 21: a login, but the password crosses in clear text, so eve's copy holds it."
    send:
      - path: [eng, sw, r1]
        label: "USER / PASS"
        color: "#c92a2a"
        pdu: {proto: FTP command, Destination port: "21", Command: PASS hunter2}
      - {path: [eng, sw, eve], label: "copy: password", color: "#c92a2a", at: 0.3}
  - caption: "SCP or SFTP, TCP port 22: a channel inside an SSH connection, with the host-key check, the key login and encryption all inherited."
    send:
      - {path: [eng, sw, r1], label: "SFTP channel", color: "#2b8a3e"}
      - {path: [eng, sw, eve], label: "copy: noise", color: "#868e96", at: 0.3}
```

```quiz
question: "SSH warns that r1's host key has changed since your last login. What's the right move?"
choices:
  - text: "Stop, and compare the new fingerprint with r1's console or the team's record before accepting"
    correct: true
    why: "Either r1 was rebuilt, or someone is in the middle. Only a path you already trust can tell them apart."
  - text: "Delete the old line in known_hosts and connect; the key changes on every reboot"
    why: "Host keys persist across reboots. That's exactly the habit an attacker in the middle counts on."
  - text: "Log in with a password instead of a key, which is safer here"
    why: "A password sent to an impostor is handed to the impostor. The host key protects against that."
```

```quiz
question: "Someone records alex's whole SSH key login. Why can't they replay it later?"
choices:
  - text: "The signature covers this session's unique identifier, so it doesn't fit any other session"
    correct: true
    why: "Each session's key exchange produces a fresh identifier; an old signature is useless."
  - text: "Because the private key is sent encrypted"
    why: "The private key is never sent at all, encrypted or not; only a signature made with it."
  - text: "Because SSH changes the user name every session"
    why: "The user name stays the same; what changes is the session identifier the signature covers."
```

```quiz
question: "Why is SCP safer than FTP for copying configurations?"
choices:
  - text: "It runs as a channel inside SSH, so it inherits encryption, the host-key check and key login"
    correct: true
    why: "FTP sends the password in clear text and can't prove the server's identity."
  - text: "It uses UDP, which can't be intercepted"
    why: "SCP runs over TCP port 22. And UDP is as easy to copy as TCP; TFTP is UDP and has no protection."
  - text: "It compresses the file so it can't be read"
    why: "Compression isn't secrecy; encryption is what makes a copy unreadable."
```

## Central accounts: AAA

### Three questions

Local accounts on every router don't scale: when someone leaves, one forgotten router keeps their
door open. **Authentication, Authorization and Accounting** (AAA) moves three questions to a
central server:

```play
zoom: next
say: >-
  Local accounts on every router don't scale: when someone leaves, one forgotten router keeps their door
  open, so Authentication, Authorization and Accounting, triple A, moves three questions to a central server.
  Who are you? That's authentication: bob, password correct. What may you do? That's authorization:
  read-only. What did you do? That's accounting: bob ran show interface at 14:02:07, from 192.168.1.10. The
  router is the client of the AAA server; the person logging in never talks to the server directly.
mark: [[authentication, authorization, accounting], ["Who are you?", authentication, '"bob, password correct"'], ~, ["What may you do?", authorization, '"read-only"'], ~, ["What did you do?", accounting, '"bob ran show interface at 14:02:07 from 192.168.1.10"'], ~, (none)]
```

| Question | Name | Example answer |
|---|---|---|
| Who are you? | authentication | "bob, password correct" |
| What may you do? | authorization | "read-only" |
| What did you do? | accounting | "bob ran `show interface` at 14:02:07 from 192.168.1.10" |

The router is the **client** of the AAA server; the person logging in never talks to the server
directly.

```play
show: next
say: >-
  Here is one login. bob logs in to r1 over SSH, and runs one command. r1 is the AAA client, and noc is the
  RADIUS server. bob types his user name and password into r1's SSH login; he never talks to the AAA server
  himself. Authentication: r1 sends an Access-Request to UDP port 1812. The user name and bob's address are
  readable; the password is hidden with the shared secret. Authorization rides in the same reply, 1.3 ms
  later: an Access-Accept, with Nokia's vendor attribute, vendor 6527, saying viewer. So r1 gives bob
  read-only rights. Accounting: r1 reports bob's command to UDP port 1813, a Start and then a Stop, so the
  record lives off the router. noc answers each one.
card: [0, ~, ~, 1, 2, ~, 3, ~, 4, ~]
mark: [["bob 192.168.1.10", "r1 (AAA client)", "noc (RADIUS)"], ~, ["r1 (AAA client)", "noc (RADIUS)"], "SSH login: bob", "may bob log in? (Access-Request)", ~, "yes, as viewer (Access-Accept)", ~, "bob ran it (Accounting Start)", "noted (Accounting-Response)"]
```

```show
title: One login, three A's
text: "bob logs in to r1 over SSH and runs one command. r1 is the AAA client; noc is the RADIUS server. tcpdump on noc in a run of services-device-management."
simplifies: "Each RADIUS packet trimmed to its code, id and the attributes that matter; authenticators and the hidden password are left out."
scene:
  type: ladder
  from: "services-device-management, tcpdump 4.99 -vv on noc eth1 and noc's radius.log"
  parties: [{bob: "bob 192.168.1.10"}, {r1: "r1 (AAA client)"}, {aaa: "noc (RADIUS)"}]
simulate:
  - caption: "bob types his user name and password into r1's SSH login. bob never talks to the AAA server himself."
    send: [{from: bob, to: r1, label: "SSH login: bob", time: "15:27:33"}]
  - caption: "Authentication: r1 sends an Access-Request to UDP port 1812. The user name and bob's address are readable; the password is hidden with the shared secret."
    send: [{from: r1, to: aaa, label: "may bob log in? (Access-Request)", pdu: {proto: RADIUS Access-Request, Code: "1", Identifier: "0x03", Dest port: "1812", User-Name: bob, Calling-Station: 192.168.1.10}, tag: [Code, User-Name]}]
  - caption: "Authorization rides in the same reply, 1.3 ms later: Access-Accept with Nokia's vendor attribute (vendor 6527) saying viewer. r1 gives bob read-only rights."
    send: [{from: aaa, to: r1, label: "yes, as viewer (Access-Accept)", pdu: {proto: RADIUS Access-Accept, Code: "2", Identifier: "0x03", Vendor: "6527", Role: viewer}, tag: [Code, Role]}]
  - caption: "Accounting: r1 reports bob's command to UDP port 1813, a Start and then a Stop, so the record lives off the router. noc answers each one."
    send:
      - {from: bob, to: r1, label: "show system aaa …"}
      - {from: r1, to: aaa, label: "bob ran it (Accounting Start)", at: 0.6, pdu: {proto: RADIUS Accounting-Request, Code: "4", Identifier: "0x04", User-Name: bob, Command: show system aaa auth…}, tag: [User-Name, Command]}
      - {from: aaa, to: r1, label: "noted (Accounting-Response)", at: 1.2}
```

### RADIUS

The **Remote Authentication Dial-In User Service** (RADIUS, RFC 2865) runs over UDP: port 1812
for authentication and authorization together, 1813 for accounting (RFC 2866). Each packet has a
fixed 20-byte head and then **attributes**:

```play
zoom: next
say: >-
  Two protocols carry these questions. The first is the Remote Authentication Dial-In User Service, RADIUS,
  RFC 2865, and it runs over UDP. Port 1812 carries authentication and authorization together, and port 1813
  carries accounting, RFC 2866. Each packet has a fixed 20-byte head, and then attributes. The Code says what
  kind of packet it is. The Identifier pairs a reply with its request. The Length is the whole packet, 20 to
  4,096 bytes. The Authenticator is a random number in an Access-Request; in a reply, it's an MD5 hash over
  the reply, the request's authenticator and the shared secret. Then come the attributes.
mark: [(none), ~, ~, [Code, Identifier, Length, Authenticator, Attributes], Code, Identifier, Length, Authenticator, Attributes]
```

```figure
type: header
title: RADIUS packet
note: "Layout from RFC 2865 §3."
fields:
  - {name: Code, bits: 8, about: "Packet type (1 Access-Request, 2 Access-Accept, 3 Access-Reject, 4 Accounting-Request)"}
  - {name: Identifier, short: ID, bits: 8, about: "Pairs a reply with its request"}
  - {name: Length, bits: 16, about: "Whole packet length in bytes (20 to 4096)"}
  - {name: Authenticator, bits: 128, highlight: true, about: "Random value in Access-Request; MD5 hash with shared secret in replies"}
  - {name: Attributes, bytes: var, about: "Zero or more Type-Length-Value attributes"}
```

```play
zoom: next
say: >-
  Each attribute is a type, a length and a value. The Type is the attribute's number. The Length counts the
  whole attribute in bytes, Type and Length included. And the Value is the attribute's data.
mark: [[Type, Length, Value], Type, Length, Value]
```

```figure
type: header
title: RADIUS attribute format
note: "Layout from RFC 2865 §5."
fields:
  - {name: Type, bits: 8, about: "Attribute number (e.g. 1 User-Name, 2 User-Password, 26 Vendor-Specific)"}
  - {name: Length, bits: 8, about: "Attribute length in bytes, including Type and Length"}
  - {name: Value, bytes: var, about: "Attribute data (length minus 2 bytes)"}
```

```play
zoom: next
say: >-
  The Code numbers are few. 1 is Access-Request, 2 Access-Accept, 3 Access-Reject, 4 Accounting-Request, 5
  Accounting-Response, and 11 Access-Challenge. The attributes include User-Name, type 1, User-Password, 2,
  NAS-IP-Address, 4, and Vendor-Specific, 26, and many more.
mark: [[Code, "1 Access-Request, 2 Access-Accept, 3 Access-Reject, 4 Accounting-Request, 5 Accounting-Response, 11 Access-Challenge"], ~, [Attributes, variable, "type, length and value: User-Name (1), User-Password (2), NAS-IP-Address (4), Vendor-Specific (26) and many more"]]
```

| Field | Size | Meaning |
|---|---|---|
| Code | 1 byte | `1` Access-Request, `2` Access-Accept, `3` Access-Reject, `4` Accounting-Request, `5` Accounting-Response, `11` Access-Challenge |
| Identifier | 1 byte | pairs a reply with its request |
| Length | 2 bytes | the whole packet, 20 to 4,096 bytes |
| Authenticator | 16 bytes | a random number in an Access-Request; in a reply, a Message Digest 5 (MD5) hash over the reply, the request's authenticator and the shared secret |
| Attributes | variable | type, length and value: `User-Name` (1), `User-Password` (2), `NAS-IP-Address` (4), `Vendor-Specific` (26) and many more |

The router and server share a **secret** that never crosses the wire. It does two jobs. It hides
the password: the password is combined, by an exclusive-or, with an MD5 hash of the secret and
the request authenticator. And it proves replies came from the real server. The RFC describes this hiding for the password only (RFC 2865 §5.2); the user name is an ordinary attribute.

```play
zoom: next
say: >-
  The router and the server share a secret that never crosses the wire. It does two jobs. It hides the
  password: the password is combined, by an exclusive-or, with an MD5 hash of the secret and the request
  authenticator. And it proves replies came from the real server. Everything else, the user name included,
  is readable.
mark: ["shared secret: never crosses the wire", ~, "hides the password: exclusive-or with an MD5 hash of the secret and the request authenticator", "proves replies came from the real server", "everything else, the user name included: readable"]
```

```mermaid
flowchart LR
  S["shared secret: never crosses the wire"] --> H["hides the password: exclusive-or with an MD5 hash of the secret and the request authenticator"]
  S --> P["proves replies came from the real server"]
  E["everything else, the user name included: readable"]
```

Authorization arrives in the same Access-Accept, as attributes: a role, a privilege level, a list
of allowed commands. Vendors define their own through **Vendor-Specific Attributes** (type 26,
followed by the vendor's registered number, such as Nokia's 6527).

RADIUS was built for dial-in modem pools, which is where the "Dial-In" in its name comes from (see
Introduction). The router in this lesson plays the part the modem server played then: the Network
Access Server that asks on the user's behalf.

<details class="deeper"><summary>Going deeper: how RADIUS hides the password, and what retries look like</summary>

The `User-Password` attribute is padded with zeros to a multiple of 16 bytes and hidden 16 bytes at
a time (RFC 2865 §5.2). With shared secret *S* and the request's 16-byte random Authenticator *A*:

- *b1* = MD5(*S* + *A*); the first block sent is the first 16 password bytes, each bit flipped
  where *b1* has a 1 (an exclusive-or)
- *b2* = MD5(*S* + first block sent); the second block is the next 16 bytes combined with *b2*
  the same way, and so on

The server, knowing *S* and seeing *A*, recomputes the same pads and applies them again, which
undoes them. A wrong secret
on either side doesn't produce an error message: the server decodes garbage, compares it with the
stored password, and answers Access-Reject. The client, holding a different secret, can't verify
that reply's Response Authenticator and must silently discard it (RFC 2865 §4.2). So a mismatched
secret shows as rejects in the server's log and as a server that never answers on the device.

RADIUS runs over UDP, so the client handles loss itself: it resends an unchanged request with the same
Identifier (RFC 5080 §2.10). What happens after repeated silence, such as marking the server
**dead** and moving to the next server in its list, depends on the implementation. The time a login takes when the first server is down
grows with the retry count times the timeout, which is why short timeouts matter during an outage.

**Accounting** uses Accounting-Request packets with an `Acct-Status-Type` attribute: `1` Start when
a session begins, `3` Interim-Update while it runs, `2` Stop with the session time and counters
when it ends. The server must answer each with an Accounting-Response, or the client resends it.

</details>

RADIUS's weak spot is its age. In 2024 the **BlastRADIUS**
attack combined a protocol flaw with an MD5 chosen-prefix collision, so that someone in the path between router and server can forge an Access-Accept ([blastradius.fail](https://www.blastradius.fail/)). The
fix is a **Message-Authenticator** attribute in every message: a hash-based message authentication
code (HMAC) over the whole packet. The longer-term answer is RADIUS over Transport Layer Security
(TLS), called RadSec (RFC 6614).

```play
zoom: next
say: >-
  RADIUS's weak spot is its age. In 2024, the Blast RADIUS attack showed that someone in the path between router
  and server can forge an Access-Accept. The attack uses an MD5 collision and a flaw in the protocol. The fix is
  a Message-Authenticator attribute in every message: a hash-based message authentication code, an HMAC, over
  the whole packet. The longer-term answer is RADIUS over Transport Layer Security, called RadSec, RFC 6614.
mark: [(none), "2024, BlastRADIUS: someone in the path can forge an Access-Accept", "a protocol flaw plus an MD5 collision", "fix: a Message-Authenticator attribute, an HMAC over the whole packet, in every message", "longer term: RADIUS over TLS, RadSec (RFC 6614)"]
```

```mermaid
flowchart LR
  W["a protocol flaw plus an MD5 collision"] --> B["2024, BlastRADIUS: someone in the path can forge an Access-Accept"]
  B --> F["fix: a Message-Authenticator attribute, an HMAC over the whole packet, in every message"]
  B --> L["longer term: RADIUS over TLS, RadSec (RFC 6614)"]
```

```quiz
question: "In a RADIUS Access-Request, which of these can someone on the path read?"
choices:
  - text: "The user name, but not the password"
    correct: true
    why: "Only User-Password is hidden, with the shared secret. Every other attribute, the user name included, is readable."
  - text: "Nothing: RADIUS encrypts the whole packet"
    why: "That's TACACS+'s approach (and even that is obfuscation). RADIUS hides only the password."
  - text: "The shared secret"
    why: "The secret never crosses the wire; it's configured on both ends."
```

### TACACS+

The **Terminal Access Controller Access-Control System Plus** (TACACS+, RFC 8907) was conceived as a general AAA protocol and is, in its standard's words, "widely deployed" for device administration of routers and similar devices.

```play
zoom: next
say: >-
  The second protocol is the Terminal Access Controller Access-Control System Plus, TACACS+, RFC 8907. It began
  as a general AAA protocol, and is now mainly used for device administration: controlling who logs in to
  network devices, and what they may do there. RADIUS uses UDP, 1812 and 1813; TACACS+ uses TCP port 49. RADIUS
  hides only the password; TACACS+ hides the whole body. RADIUS puts authentication and authorization in one
  reply; TACACS+ runs three separate exchanges. And with TACACS+, the router can ask before every command.
  RADIUS is also used for Wi-Fi, Virtual Private Networks and device logins; TACACS+ for device administration.
  But TACACS+ hides its body with an MD5-based pad that RFC 8907 itself calls obfuscation, not encryption, so it
  too belongs on a protected path.
mark: [(none), ~, [Transport, "UDP 1812, 1813", TCP 49], [What's hidden, the password only, the whole body], [The three A's, authentication and authorization in one reply, three separate exchanges], [Per-command approval, no separate exchange for it, "yes: the router can ask before every command"], [Used for, "Wi-Fi, Virtual Private Networks (VPNs), device logins", device administration], [What's hidden, the whole body]]
```

| | RADIUS | TACACS+ |
|---|---|---|
| Transport | UDP 1812, 1813 | TCP 49 |
| What's hidden | the password only | the whole body |
| The three A's | authentication and authorization in one reply | three separate exchanges |
| Per-command approval | no separate exchange for it | yes: the router can ask before every command |
| Used for | Wi-Fi, Virtual Private Networks (VPNs), device logins | device administration |

TACACS+ hides its body with an MD5-based pad that RFC 8907 itself calls obfuscation, not
encryption, so it too belongs on a protected path.

RFC 9887 (December 2025) defines a profile for running TACACS+ over TLS 1.3 ([RFC
9887](https://www.rfc-editor.org/rfc/rfc9887.html)). The Introduction tells where the protocol came from.

```play
show: next
say: >-
  Here bob is logged in to r1, which asks the TACACS+ server before running each command. bob types show
  running-config. Before running it, r1 sends an authorization request for that exact command, over TCP
  port 49. The server allows it. r1 runs the command, and sends an accounting record as a
  separate exchange. Then bob types reload. The server's policy says read-only users may not, so it answers
  FAIL, and r1 refuses the command.
card: [0, 1, ~, 2, ~, 3, ~]
mark: [[bob, r1, TACACS+ server], bob, [r1, TACACS+ server], TACACS+ server, r1, bob, [TACACS+ server, r1]]
```

<details class="deeper"><summary>Going deeper: the TACACS+ packet and its three exchanges</summary>

Every TACACS+ packet starts with a 12-byte header in clear text (RFC 8907 §4.1):

| Field | Size | Meaning |
|---|---|---|
| version | 1 byte | major 0xc, minor 0 or 1 |
| type | 1 byte | `1` authentication, `2` authorization, `3` accounting |
| seq_no | 1 byte | 1 for the client's first packet, then +1 per packet, both directions |
| flags | 1 byte | `unencrypted` (testing only), `single-connect` (reuse one TCP connection) |
| session_id | 4 bytes | random, the same for every packet of one exchange |
| length | 4 bytes | body length |

The body is combined, by an exclusive-or, with a pad built by chaining MD5 hashes of the session id, the shared key, the
version and the sequence number. A login is a conversation: the server can send `GETUSER`, then
`GETPASS`, then `PASS` or `FAIL`. Authorization is a separate exchange per request: the router
sends `service=shell cmd=show cmd-arg=interface`, the server answers `PASS_ADD`, `PASS_REPL` or
`FAIL`. Accounting sends `START`, `WATCHDOG` (an interim update) and `STOP` records, one per
command if configured, which is how auditors get "who typed what".

</details>

```show
title: TACACS+ approves each command
text: bob is logged in to r1, which asks the TACACS+ server before running each command.
simplifies: The three exchanges are shown one packet each way; the TCP connection set-up is left out.
stage:
  nodes:
    bob: {at: [40, 130], kind: host, label: bob}
    r1: {at: [260, 130], label: r1}
    tac: {at: [480, 130], kind: host, label: TACACS+ server}
  links: [bob-r1, {r1-tac: TCP 49}]
simulate:
  - caption: "bob types show running-config. Before running it, r1 sends an authorization request for that exact command over TCP port 49."
    send:
      - {path: [bob, r1], label: "show running-config", color: "#e8590c"}
      - path: [r1, tac]
        label: "AUTHOR request"
        color: "#1c7ed6"
        at: 0.8
        pdu: {proto: TACACS+ authorization, User: bob, Command: show running-config, Body: obfuscated}
        tag: [User, Command]
  - caption: "The server allows it (PASS_ADD). r1 runs the command and sends an accounting record as a separate exchange."
    send:
      - {path: [tac, r1], label: "PASS_ADD", color: "#2b8a3e"}
      - {path: [r1, tac], label: "ACCT record", color: "#1c7ed6", at: 0.8}
  - caption: "bob types reload. The server's policy says read-only users may not, so it answers FAIL and r1 refuses the command."
    send:
      - {path: [bob, r1], label: "reload", color: "#e8590c"}
      - {path: [r1, tac], label: "AUTHOR request", color: "#1c7ed6", at: 0.8}
      - {path: [tac, r1], label: "FAIL", color: "#c92a2a", at: 1.6}
```

### Method lists and falling back

Every AAA setup answers the question "what if the server is down?". The router holds an ordered
**method list**, such as "the RADIUS servers, then local accounts". Two different events can happen
at each step:

- The server **answers**: accept or reject.
- The server **doesn't answer**: no reply before the timeout.

Falling back on silence is what keeps you in when the server is down. Falling back on a *reject*
is a different decision, and a dangerous one: it means a local account works even when the central
server just said no. Platforms can differ here, so it's always worth reading
what yours does.

```show
title: Silence versus a reject
text: "r1's method list is 'noc (RADIUS), then local accounts', with exit-on-reject true. Two logins as emergency in a run of services-device-management: noc up, then noc stopped."
simplifies: "Times are the run's clocks, to the second; ssh's second try and r1's resends are left out."
scene:
  type: ladder
  from: "services-device-management, try-login on admin, tcpdump and radius.log on noc"
  parties: [{eng: engineer}, {r1: r1}, {aaa: "noc (RADIUS)"}]
simulate:
  - caption: "The server is up and has no user emergency, so it answers Access-Reject. A reject is a decision, not silence: r1 doesn't fall back to its local account, and the engineer is refused."
    send:
      - {from: eng, to: r1, label: "login: emergency", time: "15:28:12"}
      - {from: r1, to: aaa, label: "emergency? (Access-Request)", at: 0.6}
      - {from: aaa, to: r1, label: "no (Access-Reject)", at: 1.2}
      - {from: r1, to: eng, label: "Permission denied", time: "15:28:14", at: 1.8}
  - caption: "The server is stopped. r1 sends the Access-Request and hears nothing; it waits 10 s per try and resends (timeout 10, 3 attempts)."
    send:
      - {from: eng, to: r1, label: "login: emergency", time: "15:28:18"}
      - {from: r1, to: aaa, label: "emergency? (Access-Request)", at: 0.6, drop: "no answer"}
    mark: {aaa: {text: "stopped", tone: muted}}
  - caption: "Silence means 'try the next method': r1 checks its local accounts, and the engineer gets in to fix things, 35 s after starting."
    send: [{from: r1, to: eng, label: "logged in locally", time: "15:28:53"}]
    mark: {r1: {text: "local login ok", tone: ok}}
```

```play
zoom: next
say: >-
  Every AAA setup answers one question: what if the server is down? The router holds an ordered method list,
  here noc, the RADIUS server, then local accounts. At each step, two different things can happen. The
  server answers, accept or reject, or the server doesn't answer before the timeout. First, an engineer logs
  in as emergency, a user the server doesn't have. The server is up, so it answers with an Access-Reject.
mark: [[engineer, r1, "noc (RADIUS)"], ["noc (RADIUS)", r1], ~, ["no (Access-Reject)", "Access-Request, no answer (timeout 10 s, 3 attempts)"], "login: emergency", ["noc up", "emergency? (Access-Request)", "no (Access-Reject)"]]
```

```mermaid
sequenceDiagram
  participant E as engineer
  participant R as r1
  participant N as noc (RADIUS)
  Note over E,N: noc up
  E->>R: login: emergency
  R->>N: emergency? (Access-Request)
  N->>R: no (Access-Reject)
  R->>E: Permission denied
  Note over E,N: noc stopped
  E->>R: login: emergency, again
  R-xN: Access-Request, no answer (timeout 10 s, 3 attempts)
  R->>E: logged in locally, 35 s after starting
```

```play
zoom: same
say: >-
  A reject is a decision, not silence: r1 doesn't fall back to its local account, and the engineer is
  refused. Now the server is stopped. r1 sends the Access-Request, and hears nothing. It waits 10 seconds
  per try, and resends: timeout 10, 3 attempts. Silence means try the next method. r1 checks its local
  accounts, and the engineer gets in to fix things, 35 seconds after starting. Falling back on silence keeps
  you in when the server is down. Falling back on a reject is a different decision, and a dangerous one: a
  local account would work even when the central server just said no. Vendors make different choices here
  by default, so it's always worth reading what yours does.
mark: [["no (Access-Reject)", "Permission denied"], "noc stopped", ["login: emergency, again", "Access-Request, no answer (timeout 10 s, 3 attempts)"], ~, ~, "logged in locally, 35 s after starting", ["Access-Request, no answer (timeout 10 s, 3 attempts)", "logged in locally, 35 s after starting"], "no (Access-Reject)", (none)]
```

```quiz
question: "Your security team wants every command approved by the AAA server before it runs. Which protocol fits?"
choices:
  - text: "TACACS+, because authorization is its own exchange and can be asked per command"
    correct: true
    why: "r1 can ask 'may bob run this?' for each command over the same TCP connection."
  - text: "RADIUS, because it puts authorization in the Access-Accept"
    why: "That hands over the user's rights once, at login; RADIUS has no per-command question."
  - text: "Either, because both encrypt the whole body"
    why: "RADIUS hides only the password, and TACACS+'s body hiding is obfuscation, not real encryption."
```

```quiz
question: "The method list is 'RADIUS, then local'. The RADIUS server is up and sends Access-Reject. Should r1 try the local accounts?"
choices:
  - text: "No: a reject is the server's decision; fall back only when the server doesn't answer"
    correct: true
    why: "Falling back on silence keeps you in during an outage; falling back on a reject overrides the central 'no'."
  - text: "Yes: the method list says try local after RADIUS, whatever happens"
    why: "The list is for when a method can't answer. Some vendors do fall back on reject, which is why you check yours."
  - text: "Yes, but only for read-only access"
    why: "There's no such partial fallback; the question is whether the reject counts as final."
```

## Logs: syslog

### One line per event

```play
show: A link fails, and the log server hears about it
say: >-
  Syslog is the simplest idea in this lesson: every time a device writes a log message, it also sends a copy
  to a server. Here the r1 to r2 link goes down, and r1 writes a local log line. It sends a copy to the log
  server, on UDP port 514. That's classic syslog, RFC 5426, with no reply and no retries, so the device never
  knows if anyone heard. If that one packet is lost, the server never knows either. Syslog over TCP, RFC
  6587, and over TLS on port 6514, RFC 5425, add reliability and privacy.
card: [0, 1, 2, ~, 3, ~]
mark: [[r1, log server], [r1, r2], [r1, log server], log server, log server, [r1, log server]]
```

**Syslog** is the simplest idea in this lesson: every time a device writes a log message, it also
sends a copy to a server. Classic syslog uses UDP port 514 (RFC 5426), with no reply and no
retries, so the device never knows if anyone heard. Syslog over TCP (RFC 6587) and over TLS on port
6514 (RFC 5425) add reliability and privacy.

Each message starts with a **priority value** (PRI) in angle brackets that combines two numbers:
`PRI = facility × 8 + severity`. The **facility** says which part of the system wrote it: `kern`
(0), `auth` (4), `daemon` (3), and `local0` to `local7` (16 to 23), which vendors use as they
choose. The **severity** says how bad it is:

```play
zoom: next
say: >-
  Each message starts with a priority value, PRI, in angle brackets, that combines two numbers. PRI is the
  facility times 8, plus the severity. The facility says which part of the system wrote it: kern is 0,
  daemon 3, auth 4, and local0 to local7 are 16 to 23, which vendors use as they choose. The severity says
  how bad it is.
mark: ["PRI = facility × 8 + severity", ~, ["facility: which part of the system wrote it", "kern (0), daemon (3), auth (4), local0 to local7 (16 to 23)"], "severity: how bad it is"]
```

```mermaid
flowchart LR
  F["facility: which part of the system wrote it"] --> P["PRI = facility × 8 + severity"]
  S["severity: how bad it is"] --> P
  L["kern (0), daemon (3), auth (4), local0 to local7 (16 to 23)"] --- F
```

```play
zoom: next
say: >-
  Severity runs from 0, emergency, to 7, debug. In between are alert, critical, error, warning, notice and
  informational. Lower is worse, so informational and above means 0 to 6.
mark: [["0", emergency, "7", debug], [alert, critical, error, warning, notice, informational], ["0", "1", "2", "3", "4", "5", "6", emergency, alert, critical, error, warning, notice, informational]]
```

| Severity | Name | Severity | Name |
|---|---|---|---|
| 0 | emergency | 4 | warning |
| 1 | alert | 5 | notice |
| 2 | critical | 6 | informational |
| 3 | error | 7 | debug |

```play
zoom: next
say: >-
  To decode a PRI, divide it by 8. The quotient is the facility, and the remainder is the severity. 180
  divided by 8 is 22, remainder 4. So that's facility 22, local6, at severity 4, warning. And 187 is 23,
  remainder 3: facility 23, local7, at severity 3, error.
mark: [["22 remainder 4", "23 remainder 3"], [Facility, Severity], ["<180>", "22 remainder 4"], ["<180>", "22 remainder 4", "22 (local6)", "4 (warning)"], ["<187>", "23 remainder 3", "23 (local7)", "3 (error)"]]
```

| PRI | ÷ 8 | Facility | Severity |
|---|---|---|---|
| `<180>` | 22 remainder 4 | 22 (`local6`) | 4 (warning) |
| `<187>` | 23 remainder 3 | 23 (`local7`) | 3 (error) |

To decode `<180>`: 180 ÷ 8 = 22 remainder 4, so facility 22 (`local6`), severity 4 (warning).
Lower is worse, so "informational and above" means 0 to 6. The modern format (RFC 5424) then adds
a version, a full timestamp with time zone, the host and program name, and optional structured
data; the older Berkeley Software Distribution (BSD) format (RFC 3164) has no year and no time zone.

Central logging only helps if the timestamps agree (which is why the next lesson matters) and if
someone filters the noise: one busy router can send a great many lines.

The older format describes what devices already did; RFC 5424 was written later as a standard, and it
separates the message from its transport. It kept the PRI unchanged (Appendix A.1; see the fold below).

```play
zoom: next
say: >-
  After the PRI, the modern format, RFC 5424, adds a version, a full timestamp with time zone, the host and
  program name, and optional structured data. The older Berkeley Software Distribution format, RFC 3164, has
  no year and no time zone. And central logging only helps if the timestamps agree, which is why the next
  lesson matters. It also needs someone to filter the noise: one busy router can send thousands of lines an
  hour.
mark: [[PRI in angle brackets, version, full timestamp with time zone, host name and program name, optional structured data], full timestamp with time zone, ~, (none)]
```

| An RFC 5424 message, in order |
|---|
| `PRI` in angle brackets |
| version |
| full timestamp with time zone |
| host name and program name |
| optional structured data |

<details class="deeper"><summary>Going deeper: an RFC 5424 message, field by field</summary>

`<165>1 2026-12-06T14:02:07.123Z r1 sshd 4123 ID47 [origin ip="192.168.1.1"] Accepted publickey for alex`

| Part | Value | Meaning |
|---|---|---|
| `PRI` | `<165>` | 20 × 8 + 5: facility `local4`, severity notice |
| `VERSION` | `1` | the RFC 5424 format |
| `TIMESTAMP` | `2026-12-06T14:02:07.123Z` | full date, fraction of a second, time zone (`Z` = Coordinated Universal Time, UTC) |
| `HOSTNAME` | `r1` | who sent it |
| `APP-NAME`, `PROCID`, `MSGID` | `sshd 4123 ID47` | program, process, message type; `-` when unknown |
| `STRUCTURED-DATA` | `[origin ip="192.168.1.1"]` | machine-readable key-value pairs; `-` when none |
| `MSG` | `Accepted publickey for alex` | the free text |

UDP syslog has no flow control. A device that logs faster than the path can carry, or a server that
can't keep up, loses lines silently ([RFC 5426 §5.4](https://www.rfc-editor.org/rfc/rfc5426.html#section-5.4)), possibly during the incident you most want to read about. TCP
transport (RFC 6587) adds delivery, but a receiver that stops reading makes a device either block
or buffer and drop. Many devices can also rate-limit their own logging, so a flapping interface doesn't
drown everything else.

</details>

<details class="deeper"><summary>Going deeper: why there are two formats</summary>

Syslog was in use long before anyone wrote it down. It was "originally
developed" on the Berkeley Software Distribution's TCP/IP implementations, and "Eric Allman is the
original inventor and author of the syslog daemon and protocol". Those words come from RFC 3164
(August 2001), by Chris Lonvick of Cisco Systems, and that RFC is only Informational: its abstract
says it "describes the observed behavior of the syslog protocol" ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html)).
It recorded what devices already did, missing year included, rather than designing anything new.

Eight years later, Rainer Gerhards of Adiscon wrote the standard, RFC 5424 (March 2009). He gives the
reason: efforts to standardize reliable and secure syslog "suffer from the lack of a
Standards-Track and transport-independent RFC", and without one each other standard would need
to define its own syslog packet format and transport mechanism
([RFC 5424 §1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1)).

Its stated goal is "to separate
message content from message transport", which is the split the Logs section shows: one message
format, carried over UDP, TCP or TLS. RFC 5424 kept the PRI value unchanged, so
old collectors still sort new messages "into the right bins" (Appendix A.1).

</details>

```show
title: A link fails, and the log server hears about it
text: r1's interface goes down. It writes a log line and sends a copy to the log server.
simplifies: One message, one server; the timestamp and host fields are shortened.
stage:
  nodes:
    r2: {at: [40, 60], label: r2}
    r1: {at: [260, 130], label: r1}
    log: {at: [480, 130], kind: host, label: log server}
  links: [r1-r2, {r1-log: UDP 514}]
simulate:
  - caption: "The r1–r2 link goes down. r1 writes a local log line: facility local6, severity warning."
    links: {r1:r2: down}
  - caption: "It sends a copy to UDP port 514. PRI = 22 × 8 + 4 = 180, so the message starts <180>."
    send:
      - path: [r1, log]
        label: "<180> link down"
        color: "#1c7ed6"
        pdu: {proto: Syslog (RFC 5424), PRI: "<180>", Facility: 22 (local6), Severity: 4 (warning), Host: r1, Message: eth1 link down}
        tag: [PRI, Message]
  - caption: "No acknowledgment comes back: classic syslog over UDP never retries. If that one packet is lost, the server never knows. TCP or TLS transports fix that."
    send:
      - {path: [r1, log], label: "<180> link up", color: "#1c7ed6", drop: "lost, nobody knows"}
```

```quiz
question: "A syslog line starts <187>. What are its facility and severity?"
choices:
  - text: "Facility 23 (local7), severity 3 (error)"
    correct: true
    why: "187 ÷ 8 = 23 remainder 3."
  - text: "Facility 18, severity 7 (debug)"
    why: "That reads the digits, not the arithmetic. PRI = facility × 8 + severity."
  - text: "Facility 3 (daemon), severity 23"
    why: "Swapped: the quotient is the facility, and severity only goes up to 7."
```

```quiz
question: "A router sends syslog over UDP 514 and one message is lost. What happens?"
choices:
  - text: "Nothing: there's no reply or retry, so neither side ever knows"
    correct: true
    why: "Classic syslog is fire-and-forget. TCP (RFC 6587) or TLS on 6514 add reliability."
  - text: "The server asks the router to send it again"
    why: "The server doesn't know a message existed; nothing tells it one is missing."
  - text: "The router resends after a timeout"
    why: "UDP syslog has no acknowledgment for the router to wait on."
```

## Numbers: SNMP

### Managers and agents

```play
zoom: next
say: >-
  SNMP, the Simple Network Management Protocol, lets a monitoring server, the manager, read values from each
  device's agent. Queries go to UDP port 161 on the agent. Unsolicited notifications go the other way, to UDP
  port 162 on the manager.
mark: [["manager: the monitoring server", "agent: on each device"], ["queries: to UDP port 161 on the agent", "agent: on each device"], ["notifications: to UDP port 162 on the manager", "manager: the monitoring server"]]
```

```mermaid
flowchart LR
  M["manager: the monitoring server"] --> Q["queries: to UDP port 161 on the agent"] --> A["agent: on each device"]
  A --> N["notifications: to UDP port 162 on the manager"] --> M
```

The **Simple Network Management Protocol** (SNMP) lets a monitoring server, the **manager**, read
values from each device's **agent** (RFC 3411). Queries go to UDP port 161 on the agent;
unsolicited notifications go to UDP port 162 on the manager.

Every value lives at an address in a single worldwide tree, its **Object Identifier** (OID), such as
`1.3.6.1.2.1.1.5.0` for the device name. A **Management Information Base** (MIB) is a document that
defines one branch: each value's name, number, type and meaning. A scalar value ends in `.0`; a
table row ends in its index, such as the interface number.

SNMP was designed to keep the agent's job small (see Introduction). The two short tables below are the
whole of what a manager and an agent say to each other.

```play
zoom: next
say: >-
  Every value lives at an address in a single worldwide tree, its Object Identifier, or OID. A Management
  Information Base, a MIB, is a document that defines one branch: each value's name, number, type and
  meaning. A scalar value ends in dot zero, such as 1.3.6.1.2.1.1.5.0, the device name. A table row ends in
  its index, such as the interface number.
mark: ["one worldwide tree of addresses: Object Identifiers (OIDs)", "a MIB defines one branch: each value's name, number, type and meaning", "a scalar ends in .0, such as 1.3.6.1.2.1.1.5.0, the device name", "a table row ends in its index, such as the interface number"]
```

```mermaid
flowchart LR
  T["one worldwide tree of addresses: Object Identifiers (OIDs)"] --> B["a MIB defines one branch: each value's name, number, type and meaning"]
  B --> S["a scalar ends in .0, such as 1.3.6.1.2.1.1.5.0, the device name"]
  B --> R["a table row ends in its index, such as the interface number"]
```

```play
zoom: next
say: >-
  RFC 3416 defines the operations, and the manager sends four of them. GetRequest reads named values.
  GetNextRequest reads the next value after a given OID, and repeated, it walks a branch. GetBulkRequest
  does many GetNexts in one exchange. SetRequest changes a value, though it's rarely used for configuration.
mark: ["Sent by the manager (RFC 3416)", [GetRequest, read named values], [GetNextRequest, "read the next value after a given OID: repeated, it walks a branch"], [GetBulkRequest, many GetNexts in one exchange], [SetRequest, change a value (rarely used for configuration)]]
```

| Sent by the manager (RFC 3416) | Purpose |
|---|---|
| GetRequest | read named values |
| GetNextRequest | read the next value after a given OID: repeated, it **walks** a branch |
| GetBulkRequest | many GetNexts in one exchange |
| SetRequest | change a value (rarely used for configuration) |

```play
zoom: next
say: >-
  The agent sends three. A Response carries the answer, or an error. An SNMPv2-Trap reports an event,
  unasked and unacknowledged. An InformRequest reports an event the manager must acknowledge.
mark: [Sent by the agent, [Response, "the answer, or an error"], [SNMPv2-Trap, "an event, unasked and unacknowledged"], [InformRequest, an event the manager must acknowledge]]
```

| Sent by the agent | Purpose |
|---|---|
| Response | the answer, or an error |
| SNMPv2-Trap | an event, unasked and unacknowledged |
| InformRequest | an event the manager must acknowledge |

### Polling and traps

```play
show: next
say: >-
  Most of what a monitoring system graphs comes from counters that only go up, such as bytes in on an
  interface. At 12:00:00, the manager sends a GetRequest for r1's 64-bit input byte counter, to UDP port
  161, and the agent answers. The manager notes 900,000,000,000 bytes. At 12:01:00 it polls again, and the
  counter has only gone up. Now it's 900,750,000,000. The manager subtracts the last value, and divides by
  the time between polls. 750,000,000 bytes in 60 seconds is 100 megabits per second. That's why the 64-bit
  high capacity counters matter. A 32-bit byte counter wraps after about 4.3 gigabytes, which a 10 gigabits
  per second link fills in under four seconds, faster than anyone polls.
card: [0, 1, ~, 2, ~, 3, ~, ~, ~]
mark: [r1 (agent), [SNMP manager, r1 (agent)], ["12:00:00", "900,000,000,000"], [SNMP manager, r1 (agent)], ["12:01:00", "900,750,000,000"], ["900,000,000,000", "900,750,000,000"], ~, (none), ~]
```

Most of what a monitoring system graphs comes from **counters** that only go up, such as bytes in on
an interface. The manager polls every minute or so, subtracts the last value and divides by the
time between polls. The 64-bit "high capacity" counters (`ifHCInOctets`) matter: a 32-bit byte
counter wraps after about 4.3 gigabytes, which a 10 Gbit/s link fills in under four seconds, faster than
anyone polls.

```show
title: Polling a counter
text: The manager reads r1's 64-bit input byte counter on interface 1 every 60 seconds and turns two readings into a rate.
simplifies: Two polls only, and round numbers.
stage:
  nodes:
    nms: {at: [40, 130], kind: host, label: SNMP manager}
    r1: {at: [420, 130], label: r1 (agent)}
  links: [{nms-r1: UDP 161}]
tables:
  "manager: readings":
    columns: [time, ifHCInOctets.1]
    rows: []
simulate:
  - caption: "At 12:00:00 the manager sends a GetRequest for ifHCInOctets.1 to UDP port 161; the agent answers with the counter."
    send:
      - path: [nms, r1]
        label: "GetRequest"
        color: "#1c7ed6"
        pdu: {proto: SNMP GetRequest, Community: public (v2c), OID: ifHCInOctets.1}
      - path: [r1, nms]
        label: "Response"
        color: "#2b8a3e"
        at: 0.8
        pdu: {proto: SNMP Response, OID: ifHCInOctets.1, Value: "900000000000"}
    tables: {"manager: readings": {set: [["12:00:00", "900,000,000,000"]]}}
  - caption: "At 12:01:00 it polls again. The counter only goes up."
    send:
      - {path: [nms, r1], label: "GetRequest", color: "#1c7ed6"}
      - path: [r1, nms]
        label: "Response"
        color: "#2b8a3e"
        at: 0.8
        pdu: {proto: SNMP Response, OID: ifHCInOctets.1, Value: "900750000000"}
    tables: {"manager: readings": {set: [["12:01:00", "900,750,000,000"]]}}
  - caption: "750,000,000 bytes in 60 seconds is 100 Gbit/min, 100 Mbit/s. A 32-bit counter would have wrapped (it holds only about 4.3 GB) and given nonsense."
```

```play
show: next
say: >-
  Polling misses whatever happens between polls, so agents also send traps when something happens. At 12:00:20,
  the r1 to r2 link fails, and r1 sends a linkDown trap to UDP port 162 on the manager, unasked. A trap's first
  two values are always sysUpTime.0, when, and snmpTrapOID.0, what. At 12:00:40 the link recovers, and a linkUp
  trap follows. At 12:01:00 the manager polls, and the link is up. Without the traps, the 20-second outage would
  be invisible. A trap is fire and forget, and an inform is acknowledged, so the sender can resend it.
card: [0, 1, ~, 2, 3, ~, ~]
mark: [[SNMP manager, r1 (agent)], [r1 (agent), r2], r1 (agent), [r1 (agent), r2], [SNMP manager, r1 (agent)], ~, [SNMP manager, r1 (agent)]]
```

Polling misses whatever happens between polls, so agents also send **traps** when something
happens: a link down, a power supply failed. A trap's first two values are always `sysUpTime.0`
(when) and `snmpTrapOID.0` (what). A trap is fire-and-forget; an **inform** is acknowledged with a
Response, and whether to resend one that isn't is up to the sender ([RFC 3416 §2.2 and
§4.2.7](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.7)).

<details class="deeper"><summary>Going deeper: what an SNMP message carries</summary>

SNMP messages are encoded with the Basic Encoding Rules of Abstract Syntax Notation One: every
item is a type byte, a length and a value. A version 2c GetRequest is:

| Part | Example | Notes |
|---|---|---|
| version | `1` | 0 = v1, 1 = v2c, 3 = v3 |
| community | `public` | clear text |
| protocol data unit (PDU) type | `0xA0` GetRequest | `0xA1` GetNext, `0xA2` Response, `0xA3` Set, `0xA5` GetBulk, `0xA6` Inform, `0xA7` Trap |
| request-id | `1834` | pairs the Response with the request |
| error-status, error-index | `0`, `0` | in a Response: what went wrong, and which variable |
| variable bindings | `1.3.6.1.2.1.1.5.0 = NULL` | a list of OID and value pairs; `NULL` in a request |

The answer for a missing object is not an error in v2c but a value: `noSuchObject`,
`noSuchInstance`, or `endOfMibView` at the end of a walk. GetBulk adds two numbers:
**non-repeaters** (the first N OIDs are read once) and **max-repetitions** (each remaining OID is
walked that many steps), so a whole interface table can come back in one or two packets.

</details>

```show
title: A trap fills the gap between polls
text: The manager polls r1 once a minute. Between polls, r1's link to r2 flaps.
simplifies: One trap and one poll; real agents can send several varbinds and the poll interval varies.
stage:
  nodes:
    nms: {at: [40, 130], kind: host, label: SNMP manager}
    r1: {at: [260, 130], label: r1 (agent)}
    r2: {at: [480, 130], label: r2}
  links: [{nms-r1: mgmt}, r1-r2]
simulate:
  - caption: "At 12:00:20 the r1–r2 link fails. r1 sends a linkDown trap to UDP port 162 on the manager, unasked."
    links: {r1:r2: down}
    send:
      - path: [r1, nms]
        label: "linkDown trap"
        color: "#c92a2a"
        pdu: {proto: SNMPv2-Trap, sysUpTime.0: 3 days 4 h, snmpTrapOID.0: linkDown, ifIndex: "2"}
        tag: [snmpTrapOID.0, ifIndex]
  - caption: "At 12:00:40 the link recovers, and a linkUp trap follows. A trap is fire-and-forget; an inform would be acknowledged."
    links: {r1:r2: up}
    send:
      - {path: [r1, nms], label: "linkUp trap", color: "#2b8a3e"}
  - caption: "At 12:01:00 the manager polls: the link is up. Without the traps, the 20-second outage would be invisible."
    send:
      - {path: [nms, r1], label: "GetRequest ifOperStatus", color: "#1c7ed6"}
      - {path: [r1, nms], label: "up(1)", color: "#2b8a3e", at: 0.8}
```

### Versions and security

```play
zoom: next
say: >-
  SNMP versions 1 and 2c control access with a community string, like a shared password. It travels in clear
  text, with no protection at all. Many devices ship with the community public, and scanners try it first.
  Even read-only access leaks interface names, addresses and neighbors. So v2c belongs only on a protected
  management network, and v3 everywhere else.
mark: [[access control, "a community string, like a shared password"], [protection, "none: the community travels in clear text"], "a community string, like a shared password", (none), "SNMPv1, v2c"]
```

| SNMPv1, v2c | |
|---|---|
| access control | a **community** string, like a shared password |
| protection | none: the community travels in clear text |

```play
zoom: next
say: >-
  SNMPv3 has named users, the User-based Security Model. It also has views of the tree, the View-based
  Access Control Model. At authNoPriv, messages are signed and replays
  refused. At authPriv, they're signed and also encrypted.
mark: [[users, "named users: User-based Security Model (USM, RFC 3414)"], [views, "views of the tree: View-based Access Control Model (VACM, RFC 3415)"], [authNoPriv, "signed, replays refused"], [authPriv, signed and encrypted]]
```

| SNMPv3 | |
|---|---|
| users | named users: User-based Security Model (USM, RFC 3414) |
| views | views of the tree: View-based Access Control Model (VACM, RFC 3415) |
| `authNoPriv` | signed, replays refused |
| `authPriv` | signed and encrypted |

Anyone who can read a community string (even a well-known one such as `public`), which travels in clear text, can use it. Even read-only access
leaks interface names, addresses and neighbors, so v2c belongs only on a protected management
network, and v3 everywhere else.

SNMPv3 was the answer to version 2c, which had the most support but no security ([RFC 3410
§5](https://www.rfc-editor.org/rfc/rfc3410.html#section-5); see the fold below).

<details class="deeper"><summary>Going deeper: why the jump from 2c to 3</summary>

Version 1 had only "a trivial authentication scheme based on
community strings", which RFC 3410 calls "a known fundamental weakness". The first SNMPv2 (RFCs
1441 to 1452, around 1993 to 1995) came with a "party-based" security model, but it and a rival,
SNMPv2u, were either declared Historic or never reached the standards track.

Of the candidates,
the community-based version, 2c, "had the most support within the IETF but had no security and
administration", while the others "had security but lacked a consensus of support". A new SNMPv3
working group then treated security and administration as the most critical need, and its answer
is the USM and VACM described in the SNMP section ([RFC 3410 §3.4, §5 and §8](https://www.rfc-editor.org/rfc/rfc3410.html#section-5),
December 2002, J. Case, R. Mundy, D. Partain and B. Stewart).

The "c" in v2c refers to that
community framework: version 2's operations in version 1's community message wrapper ([RFC 1901](https://www.rfc-editor.org/rfc/rfc1901.html)).

</details>

<details class="deeper"><summary>Going deeper: how SNMPv3 protects a message</summary>

SNMPv3 identifies every agent by an **engine ID**, a unique string usually built from the vendor's
number and a Media Access Control (MAC) or Internet Protocol (IP) address. Keys are not the
password itself. The password is stretched into a key with a hash, then **localized** by hashing it
again with the engine ID (RFC 3414 §2.6). So a key stolen from one router doesn't work on another
with the same password.

Each message carries the engine ID, `msgAuthoritativeEngineBoots` (how many times the agent has
restarted) and `msgAuthoritativeEngineTime` (seconds since). A message more than 150 seconds away
from the agent's clock is refused as `notInTimeWindow`, which stops replays. The first request a
manager sends is therefore a "discovery" that learns the engine ID, boots and time.

| Level | What's added | Algorithms |
|---|---|---|
| `noAuthNoPriv` | a user name only | none |
| `authNoPriv` | a keyed hash (HMAC) over the message | MD5 or SHA-1 (RFC 3414); SHA-2 (RFC 7860) |
| `authPriv` | the above, and the PDU encrypted | Data Encryption Standard, DES (RFC 3414) or Advanced Encryption Standard, AES-128 (RFC 3826) |

Typical v3 faults show up as distinct counters on the agent: `usmStatsUnknownUserNames`,
`usmStatsWrongDigests` (wrong auth password or algorithm), `usmStatsDecryptionErrors` (wrong
privacy password) and `usmStatsNotInTimeWindows`.

</details>

```quiz
question: "A busy 10 Gbit/s link graphs as 0 bit/s for one poll in every few. Why?"
choices:
  - text: "The poller reads a 32-bit counter, which wraps several times between polls"
    correct: true
    why: "A 32-bit byte counter holds about 4.3 GB, under four seconds at 10 Gbit/s. Use the 64-bit ifHC counters."
  - text: "The link really stops for a minute every few minutes"
    why: "Users would notice; the pattern matches a counter wrapping, not an outage."
  - text: "SNMP responses are lost on busy links"
    why: "A lost response shows as a gap, not as a 0 rate; and it would be random, not regular."
```

```quiz
question: "Why does a monitoring system need traps even when it polls every minute?"
choices:
  - text: "A failure that comes and goes between polls is invisible to polling, and one that stays is seen up to a minute late"
    correct: true
    why: "A trap is sent when the event happens; a poll only shows the state at that moment."
  - text: "Traps are more reliable than polls"
    why: "Traps are fire-and-forget and can be lost; informs are acknowledged. Their value is timing."
  - text: "Polling can't read interface status"
    why: "It can (ifOperStatus); it just can't see what happened between polls."
```

```quiz
question: "A router answers SNMPv2c with the community public. Why is that a problem even read-only?"
choices:
  - text: "Anyone who can reach it reads interface names, addresses and neighbors, and the community travels in clear text"
    correct: true
    why: "That's a map of the network. v2c belongs on a protected management network; v3 everywhere else."
  - text: "Read-only access lets attackers change the configuration"
    why: "Read-only can't write. The harm is what it reveals."
  - text: "It isn't: public is only a default label"
    why: "Scanners try public first; it's effectively a shared password everyone knows."
```

## After SNMP: models and streaming

```play
show: next
say: >-
  SNMP can only show what someone wrote a MIB for, and polling caps how fresh the data is. The manager asks,
  every minute, for each value it wants, and anything that happens between asks is missed. Modern routers
  can also stream their data. The collector subscribes once to a path, over the gRPC Network Management
  Interface, gNMI. From then on, r1 pushes updates every few seconds, or the moment something changes, with
  no further asking.
card: [0, 1, ~, 2, 3]
mark: [[SNMP manager, r1], [SNMP manager, r1], r1, [gNMI collector, r1], [r1, gNMI collector]]
```

SNMP can only show what someone wrote a MIB for, and polling caps how fresh the data is. Modern
routers describe all their configuration and state in **YANG** (Yet Another Next Generation) data
models (RFC 7950).

They can also **stream** it. The collector subscribes once, over the gRPC
Network Management Interface (gNMI). Then the router sends updates every few seconds, or the moment
something changes. Paths are readable
(`/interface[name=ethernet-1/1]/statistics/in-octets`), and the same models drive configuration.
SNMP still serves monitoring well (RFC 3535; see the fold below), but new automation is built on models.

```show
title: Polling versus streaming
text: The same input counter on r1, read by SNMP polling and by a gNMI subscription.
simplifies: Update intervals are shortened, and the gRPC session set-up is left out.
stage:
  nodes:
    nms: {at: [40, 60], kind: host, label: SNMP manager}
    col: {at: [40, 220], kind: host, label: gNMI collector}
    r1: {at: [420, 140], label: r1}
  links: [nms-r1, col-r1]
simulate:
  - caption: "SNMP: the manager asks, every minute, for each value it wants. Anything that happens between asks is missed."
    send:
      - {path: [nms, r1], label: "GetRequest (every 60 s)", color: "#1c7ed6"}
      - {path: [r1, nms], label: "Response", color: "#2b8a3e", at: 0.8}
  - caption: "gNMI: the collector subscribes once to a YANG path."
    send:
      - path: [col, r1]
        label: "Subscribe"
        color: "#1c7ed6"
        pdu: {proto: gNMI SubscribeRequest, Path: "…/ethernet-1/1]/statistics/in-octets", Mode: sample every 5 s}
        tag: [Mode]
  - caption: "From then on r1 pushes updates on its own, every few seconds or the moment the value changes, with no further asking."
    send:
      - {path: [r1, col], label: "update", color: "#2b8a3e"}
      - {path: [r1, col], label: "update", color: "#2b8a3e", at: 0.6}
      - {path: [r1, col], label: "update", color: "#2b8a3e", at: 1.2}
```

<details class="deeper"><summary>Going deeper: the meeting that started the turn</summary>

In June 2002 the Internet Architecture Board invited
operators and protocol developers to a network management workshop in Reston, Virginia. J.
Schoenwaelder's report, RFC 3535 (May 2003), records the verdict: "SNMP works reasonably well for
device monitoring", but it "is not widely used today for network device configuration". One reason
it gives: "There is too little deployment of writable MIB modules." The workshop recommended that
the IETF focus on standardizing configuration management, and on "XML-based device configuration
and management technologies", XML being the Extensible Markup Language ([RFC 3535 §2.1, §5 and §6](https://www.rfc-editor.org/rfc/rfc3535.html#section-2.1)).

P. Shafer's RFC 6244 (June 2011) traces the line from there: based on those directions, the
working group for the Network Configuration Protocol (NETCONF) was formed, and NETCONF and YANG
"address many of the issues raised" at that workshop
([RFC 6244 §1 and §3.2](https://www.rfc-editor.org/rfc/rfc6244.html#section-1)). The rarely used
SetRequest in the SNMP tables is the configuration gap the workshop described.

</details>

```play
zoom: next
say: >-
  What a router streams is described in YANG data models, RFC 7950, which cover all of its configuration and
  state. Paths are readable, such as the input byte counter of interface ethernet-1/1. And the same models drive
  configuration. SNMP works reasonably well for device monitoring, but new automation is built on models.
mark: ["YANG data models (RFC 7950): all configuration and state", "readable paths: /interface[name=ethernet-1/1]/statistics/in-octets", "the same models drive configuration", ["YANG data models (RFC 7950): all configuration and state", "the same models drive configuration"]]
```

```mermaid
flowchart LR
  Y["YANG data models (RFC 7950): all configuration and state"] --> S["streamed over gNMI: updates every few seconds, or the moment something changes"]
  Y --> P["readable paths: /interface[name=ethernet-1/1]/statistics/in-octets"]
  Y --> C["the same models drive configuration"]
```

```quiz
question: "What does gNMI streaming give that SNMP polling doesn't?"
choices:
  - text: "The router pushes updates after one subscription, so data is fresh to seconds, over readable YANG paths"
    correct: true
    why: "Polling caps freshness at the poll interval and can only read what a MIB defines."
  - text: "It works without any data model"
    why: "It's built on YANG models; the paths come from them."
  - text: "It replaces syslog"
    why: "Logs and telemetry are different jobs; gNMI streams state and counters."
```

## Seen in a running lab

In `services-logging-snmp`, the SR Linux router r1 sends its log to `nms` (`192.168.2.10`) and
answers SNMP queries from it, once the lab's first two tasks are done. Pulling the pc1–r1 cable for
five seconds and putting it back produces these lines in nms's log (trimmed to the matching lines),
and three SNMP queries read r1's name, uptime and interface names:

```play
zoom: next
say: >-
  In the logging and SNMP lab, the SR Linux router r1 sends its log to the server nms, and answers SNMP
  queries from it. Pulling the pc1 to r1 cable for five seconds, and putting it back, produces four matching
  lines in nms's log.
mark: [["r1, the SR Linux router: sends its log, answers SNMP", "nms (192.168.2.10): receives the log, sends SNMP queries"], "nms (192.168.2.10): receives the log, sends SNMP queries"]
```

```mermaid
flowchart LR
  R["r1, the SR Linux router: sends its log, answers SNMP"] --> N["nms (192.168.2.10): receives the log, sends SNMP queries"]
  N --> R
```

```text
nms# grep -E "now (down|up)" /var/log/remote.log | tail -n 4
04:45:14 from 192.168.2.1: <180>1 2026-12-09T04:45:14.585887+00:00 r1 sr_net_inst_mgr - - -  netinst|2819|2819|00042|W: The interface ethernet-1/1.0 in network-instance default is now down for reason: the subinterface is operationally down
04:45:20 from 192.168.2.1: <181>1 2026-12-09T04:45:20.049838+00:00 r1 sr_chassis_mgr - - -  chassis|2981|2981|00130|N: Interface ethernet-1/1 is now up
04:45:20 from 192.168.2.1: <181>1 2026-12-09T04:45:20.049871+00:00 r1 sr_chassis_mgr - - -  chassis|2981|2981|00131|N: The subinterface ethernet-1/1.0 is now up
04:45:20 from 192.168.2.1: <181>1 2026-12-09T04:45:20.050096+00:00 r1 sr_net_inst_mgr - - -  netinst|2819|2819|00043|N: The interface ethernet-1/1.0 in network-instance default is now up
```

```play
zoom: next
say: >-
  Each line starts with the time nms received it, and the sender. Then comes the message as r1 sent it,
  starting with the PRI, 180. 180 is 22 times 8, plus 4: facility local6, at severity warning, for the down
  message. The up messages are 181: the same facility, at severity notice, 5. The 1 after the PRI is the
  syslog version, RFC 5424. Then come an exact timestamp, the host name r1, and the program that wrote the
  message. SR Linux repeats the severity as a letter in its own text, W for warning, and N for notice.
mark: [[received, "04:45:14 from 192.168.2.1"], [PRI (down), "<180>"], [PRI (down), "<180>", "180 = 22 × 8 + 4: facility local6, severity warning"], [PRI (up), "<181>", "181 = 22 × 8 + 5: facility local6, severity notice (5)"], [version, "1", syslog version (RFC 5424)], [timestamp, "2026-12-09T04:45:14.585887+00:00", host, r1, program, sr_net_inst_mgr], [severity letter, "W: and N:", SR Linux repeats the severity]]
```

| Part of the first log line | Value | Meaning |
|---|---|---|
| received | `04:45:14 from 192.168.2.1` | when nms received it, and the sender |
| PRI (down) | `<180>` | 180 = 22 × 8 + 4: facility local6, severity warning |
| PRI (up) | `<181>` | 181 = 22 × 8 + 5: facility local6, severity notice (5) |
| version | `1` | syslog version (RFC 5424) |
| timestamp | `2026-12-09T04:45:14.585887+00:00` | exact time |
| host | `r1` | host name |
| program | `sr_net_inst_mgr` | the program that wrote the message |
| severity letter | `W:` and `N:` | SR Linux repeats the severity |

```play
zoom: next
say: >-
  Three SNMP queries read r1's name, uptime and interface names. The answers name each value by its object
  identifier. sysName.0 is 1.3.6.1.2.1.1.5.0 in numbers, and the .0 marks the single instance of a scalar.
  sysUpTime counts in hundredths of a second, so 3900 is 39 seconds. That's the time since r1's SNMP agent
  started, when the lab's task turned it on. The walk shows that interface rows are indexed by ifIndex, a
  number the device chooses, not 1, 2, 3. SR Linux gives the port ethernet-1/1 index 16382, and its
  subinterface ethernet-1/1.0 index 1. And lab-ro is the community string, sent in clear text, which is the
  weakness SNMPv3 fixes.
mark: [["nms# snmpget -v2c -c lab-ro 192.168.2.1 sysName.0 sysUpTime.0", "nms# snmpget -v2c -c lab-ro -On 192.168.2.1 sysName.0", "nms# snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName | head -n 4"], "SNMPv2-MIB::sysName.0 = STRING: r1", ".1.3.6.1.2.1.1.5.0 = STRING: r1", "DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (3900) 0:00:39.00", ~, ["IF-MIB::ifName.1 = STRING: ethernet-1/1.0", "IF-MIB::ifName.16382 = STRING: ethernet-1/1", "IF-MIB::ifName.32769 = STRING: ethernet-1/2.0", "IF-MIB::ifName.49150 = STRING: ethernet-1/2"], ["IF-MIB::ifName.1 = STRING: ethernet-1/1.0", "IF-MIB::ifName.16382 = STRING: ethernet-1/1"], "-c lab-ro"]
```

```text
nms# snmpget -v2c -c lab-ro 192.168.2.1 sysName.0 sysUpTime.0
SNMPv2-MIB::sysName.0 = STRING: r1
DISMAN-EVENT-MIB::sysUpTimeInstance = Timeticks: (3900) 0:00:39.00
nms# snmpget -v2c -c lab-ro -On 192.168.2.1 sysName.0
.1.3.6.1.2.1.1.5.0 = STRING: r1
nms# snmpwalk -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName | head -n 4
IF-MIB::ifName.1 = STRING: ethernet-1/1.0
IF-MIB::ifName.16382 = STRING: ethernet-1/1
IF-MIB::ifName.32769 = STRING: ethernet-1/2.0
IF-MIB::ifName.49150 = STRING: ethernet-1/2
```

Each log line starts with the time nms received it and the sender, then the message as r1 sent it.
`<180>` is the PRI: 180 = 22 × 8 + 4, facility `local6`, severity warning, for the "down" message;
the "up" messages are `<181>`, the same facility at severity notice (5).

The `1` after the PRI is the
syslog version (RFC 5424), followed by an exact timestamp, the host name `r1` and the program that
wrote the message. SR Linux repeats the severity as a letter in its own text (`W:`, `N:`).

The SNMP answers name each value by its object identifier. `sysName.0` is `.1.3.6.1.2.1.1.5.0` in
numbers (`-On`); the `.0` marks the single instance of a scalar. `sysUpTime` counts in hundredths of a
second: 3900 is 39 seconds, the time since r1's SNMP agent started when the lab's task turned it on.

The walk shows that interface rows are indexed by `ifIndex`, a number the device chooses, not 1, 2,
3: SR Linux gives the port `ethernet-1/1` index 16382 and its subinterface `ethernet-1/1.0` index 1.
`-c lab-ro` is the community string, sent in clear text, which is the weakness SNMPv3 fixes.

## Summary

- The management plane is how people and tools run the router. Out-of-band access survives a broken
  network, and in-band access needs no second one.
- SSH encrypts the session and proves both sides. The host key proves the server, and a signature
  over this session proves the user.
- A changed host key means a rebuilt router or someone in the middle. Compare fingerprints over a
  path you trust before accepting it.
- AAA answers three questions on one server: who are you, what may you do, and what did you do?
- RADIUS hides only the password and gives rights once, with the Accept. TACACS+ hides the whole
  body and can approve every command.
- Fall back to local accounts when the server is silent. Falling back on a reject overrides the
  server's "no".
- Classic syslog is one UDP datagram per event with no reply. Its PRI packs facility and severity
  into one number.
- SNMP polling reads counters on a schedule and traps report events at once. SNMPv3 adds users,
  signatures and encryption, and YANG with gNMI adds streaming.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Out-of-band management | Reaching the router over a separate network that carries only management traffic | The management plane |
| Host key | The key a server signs the exchange with, to prove its identity | Two proofs |
| Trust on first use | Accepting a new host key the first time you see it | Two proofs |
| RADIUS | AAA over UDP that hides only the password | RADIUS |
| TACACS+ | AAA over TCP port 49 with three separate exchanges and per-command approval | TACACS+ |
| Message-Authenticator | A keyed hash over the whole RADIUS packet, the fix for BlastRADIUS | RADIUS |
| Method list | The ordered ways to check a login, such as RADIUS and then local accounts | Method lists and falling back |
| Priority value (PRI) | Facility × 8 + severity, at the start of a syslog message | One line per event |
| Object Identifier (OID) | A value's address in one worldwide tree | Managers and agents |
| Trap | An event the agent sends unasked and unacknowledged | Polling and traps |
| Community | A string like a shared password, sent in clear text | Versions and security |
| YANG | Data models that describe a router's configuration and state | After SNMP: models and streaming |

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

   TACACS+. It keeps authorization as its own exchange, so the router can ask "may bob run this?"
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

- [SSH Communications Security, "SSH (Secure Shell)": History of the SSH protocol](https://www.ssh.com/academy/ssh): the 1995 incident on a Finnish university network, the sniffer on a backbone server holding thousands of user names and passwords, the first version published in July 1995 (What Telnet got wrong)
- Tatu Ylönen, ["SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/), USENIX Security Symposium 1996: SSH as a replacement for rsh, rlogin, rcp, rdist and telnet; in use at thousands of sites in at least 50 countries in March 1996 (What Telnet got wrong)
- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html), [RFC 4252](https://www.rfc-editor.org/rfc/rfc4252.html), [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253.html) ([§7.1, §7.2, §8](https://www.rfc-editor.org/rfc/rfc4253.html#section-7.1)), [RFC 4254](https://www.rfc-editor.org/rfc/rfc4254.html): the SSH architecture and its three layers; algorithm negotiation, key derivation, the exchange hash
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865.html) ([§4.2, §5.2](https://www.rfc-editor.org/rfc/rfc2865.html#section-5.2)) and [RFC 2866](https://www.rfc-editor.org/rfc/rfc2866.html) ([§5.1](https://www.rfc-editor.org/rfc/rfc2866.html#section-5.1)): RADIUS and RADIUS accounting; password hiding, discarding bad replies, Acct-Status-Type
- [RFC 6614](https://www.rfc-editor.org/rfc/rfc6614.html): RADIUS over TLS
- [BlastRADIUS](https://www.blastradius.fail/): the 2024 attack on RADIUS's MD5 response authenticator
- [RFC 8907](https://www.rfc-editor.org/rfc/rfc8907.html) ([§4.1](https://www.rfc-editor.org/rfc/rfc8907.html#section-4.1)): TACACS+; the header and body obfuscation
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html) ([§6](https://www.rfc-editor.org/rfc/rfc5424.html#section-6)), [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426.html), [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html), [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html): the syslog message format and its transports (UDP, TLS, TCP)
- [RFC 3411](https://www.rfc-editor.org/rfc/rfc3411.html), [RFC 3414](https://www.rfc-editor.org/rfc/rfc3414.html) ([§2.6, §3.2](https://www.rfc-editor.org/rfc/rfc3414.html#section-2.6)), [RFC 3415](https://www.rfc-editor.org/rfc/rfc3415.html), [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416.html): SNMP architecture, USM (with key localization and the 150-second time window), VACM, and operations (PDUs, GetBulk and the v2 exception values)
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): the Interfaces MIB and its 64-bit counters
- [RFC 7950](https://www.rfc-editor.org/rfc/rfc7950.html): YANG 1.1
- [RFC 6192 §1](https://www.rfc-editor.org/rfc/rfc6192.html#section-1): the control plane is more susceptible to being overwhelmed (The management plane fold)
- [Cisco ASR 1000, Using the Management Ethernet Interface](https://www.cisco.com/c/en/us/td/docs/routers/asr1000/software/configuration/xe-17/asr1000-sw-config-xe-17/mgmt-ether-asr.html): the `Mgmt-intf` management VRF
- [OpenSSH 8.8](https://www.openssh.org/txt/release-8.8), [9.0](https://www.openssh.org/txt/release-9.0) and [10.0](https://www.openssh.org/txt/release-10.0) release notes: SHA-1 RSA signatures disabled, scp over SFTP, SSH version 2 only
- [RFC 1350](https://www.rfc-editor.org/rfc/rfc1350.html) (TFTP has no login or access control), [RFC 2577 §5](https://www.rfc-editor.org/rfc/rfc2577.html#section-5) (FTP passwords in clear text), [RFC 5080 §2.10](https://www.rfc-editor.org/rfc/rfc5080.html#section-2.10) (RADIUS retransmission), [RFC 5426 §5.4](https://www.rfc-editor.org/rfc/rfc5426.html#section-5.4) (UDP syslog loss)
- [RFC 8731](https://www.rfc-editor.org/rfc/rfc8731.html): curve25519 key exchange for SSH; [Terrapin](https://terrapin-attack.com/): the 2023 prefix-truncation attack
- [RFC 3826](https://www.rfc-editor.org/rfc/rfc3826.html) and [RFC 7860](https://www.rfc-editor.org/rfc/rfc7860.html): AES privacy and SHA-2 authentication for SNMPv3
- [ssh_config(5)](https://man.openbsd.org/ssh_config): default `KexAlgorithms`, `RekeyLimit` (1G–4G depending on the cipher)
- [SR Linux, Security hardening using CPM filters](https://documentation.nokia.com/srlinux/24-7/books/advanced-solutions/security-harden-use-cpm-filters.html): control-plane protection on SR Linux
- John Vollbrecht, ["History of the RADIUS Server"](https://www.interlinknetworks.com/app_notes/History_of_RADIUS.htm), Interlink Networks: Merit Network's 1991 search for dial servers, Livingston's RADIUS response and the Portmaster client (Where RADIUS came from)
- C. Rigney, A. Rubens, W. Simpson and S. Willens, ["Remote Authentication Dial In User Service (RADIUS)"](https://www.rfc-editor.org/rfc/rfc2058.html), RFC 2058, January 1997: the first RADIUS RFC and the problem of dispersed modem pools (Where RADIUS came from)
- C. Finseth, ["An Access Control Protocol, Sometimes Called TACACS"](https://www.rfc-editor.org/rfc/rfc1492.html), RFC 1492, July 1993: dial-up access points on the ARPANET, the extended TACACS of Cisco terminal servers (An old name, a late standard)
- [RFC 8907 §1 and §10.1](https://www.rfc-editor.org/rfc/rfc8907.html#section-10.1): "The Draft", never standardized; no security mechanism meeting modern requirements (An old name, a late standard)
- T. Dahm, J. Heasley, D. Medway Gash and A. Ota, ["Terminal Access Controller Access-Control System Plus (TACACS+) over TLS 1.3"](https://www.rfc-editor.org/rfc/rfc9887.html), RFC 9887, December 2025: the TLS 1.3 profile that updates RFC 8907 (An old name, a late standard)
- C. Lonvick, ["The BSD syslog Protocol"](https://www.rfc-editor.org/rfc/rfc3164.html), RFC 3164, August 2001: observed behavior, BSD origin, Eric Allman as inventor (Acknowledgements) (Why there are two formats)
- R. Gerhards, ["The Syslog Protocol"](https://www.rfc-editor.org/rfc/rfc5424.html), RFC 5424, March 2009: why a Standards-Track, transport-independent format was needed (§1); the PRI kept for older collectors (Appendix A.1) (Why there are two formats)
- V. Cerf, ["IAB Recommendations for the Development of Internet Network Management Standards"](https://www.rfc-editor.org/rfc/rfc1052.html), RFC 1052, April 1988: SNMP for the short term, the ISO framework for the long term, keep SNMP simple (Why "simple")
- J. Case, M. Fedor, M. Schoffstall and J. Davin, ["A Simple Network Management Protocol"](https://www.rfc-editor.org/rfc/rfc1067.html), RFC 1067, August 1988, and [RFC 1157 §3.1](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.1), May 1990: SNMP's August 1988 specification; minimizing the agent's functions as a design goal (Why "simple")
- J. Case, R. Mundy, D. Partain and B. Stewart, ["Introduction and Applicability Statements for Internet-Standard Management Framework"](https://www.rfc-editor.org/rfc/rfc3410.html), RFC 3410, December 2002, §3.4, §5 and §8: party-based SNMPv2, v2c and v2u, why SNMPv3 (Why the jump from 2c to 3)
- J. Case, K. McCloghrie, M. Rose and S. Waldbusser, ["Introduction to Community-based SNMPv2"](https://www.rfc-editor.org/rfc/rfc1901.html), RFC 1901, January 1996: SNMPv2c, the v1 community framework reused for v2 messages (Why the jump from 2c to 3)
- J. Schoenwaelder, ["Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), RFC 3535, May 2003, §2.1, §5 and §6: SNMP for monitoring but not configuration; the XML configuration recommendations (The meeting that started the turn)
- P. Shafer, ["An Architecture for Network Management Using NETCONF and YANG"](https://www.rfc-editor.org/rfc/rfc6244.html), RFC 6244, June 2011, §1 and §3.2: NETCONF's origin in the 2002 workshop (The meeting that started the turn)
