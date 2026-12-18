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

<details class="deeper"><summary>Going deeper: management VRFs (Virtual Routing and Forwarding instances) and control-plane protection</summary>

A management network is kept apart inside the router too. The management port lives in its own
routing table, a **VRF** instance. Then a default route learned from the Internet can't pull
management replies out of the wrong interface, and a mistake in the main routing table can't cut
the way in. SR Linux's `mgmt` network instance is exactly this; Cisco calls
it `Mgmt-intf` or a management VRF; Linux uses a VRF device.

Everything addressed to the router itself (logins, routing protocols, pings) is handled by the
router's own processor, which is far slower than its forwarding chip. A flood of packets *to* the
router can starve the routing protocols and drop sessions. **Control-plane protection** puts a
filter and a rate limit in front of the processor:

- only known management sources may reach Secure Shell (SSH);
- only configured neighbours may reach the Border Gateway Protocol (BGP) port;
- everything else gets a small, policed share.

Cisco calls it Control Plane Policing (CoPP); SR Linux applies a `cpm-filter`; on Linux it's an
nftables chain on the `input` hook.

</details>

```show
title: Two ways in, and why you keep both
text: An engineer in the operations room reaches r2 in-band, through r1, and out-of-band, through a separate management switch. Then the r1–r2 link fails.
simplifies: One router path and one management switch; real out-of-band networks often have their own firewall and Internet link.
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
  - caption: "A routing mistake or a fibre cut takes the r1–r2 link down. The in-band session dies with it, and so does the way to fix it."
    links: {r1:r2: down}
    send:
      - {path: [noc, r1, r2], label: "SSH · in-band", color: "#c92a2a", drop: "link down"}
  - caption: "Out-of-band: the management switch reaches r2's management port on a separate network. The way in still works while the main network is broken."
    send:
      - {path: [noc, oob, r2], label: "SSH · out-of-band", color: "#2b8a3e"}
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

Telnet, the original remote login, sends everything, password included, in clear text. And it
can't tell you whether the box that answered is really your router. **Secure Shell (SSH)** fixes
both. It runs over the Transmission Control Protocol (TCP), port 22. It is built in three layers
(Request for Comments (RFC) 4251):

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

<details class="deeper"><summary>Going deeper: the key exchange, step by step</summary>

The plain idea: two strangers on a public line agree on a secret that a listener can't work out,
then use it to encrypt everything.

1. **Version lines.** Each side sends `SSH-2.0-<software>` in clear text. A device offering
   `SSH-1.99` or `SSH-1.5` still speaks the broken version 1.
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
and is negotiated in `KEXINIT`.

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
        pdu: {proto: Telnet data, Destination port: "23", Payload: "login: alex / password: hunter2"}
      - {path: [alex, sw, eve], label: "copy: readable", color: "#c92a2a", at: 0.3}
  - caption: "SSH (TCP port 22) opens with version lines in clear text, then both sides list the algorithms they support (KEXINIT)."
    send:
      - path: [alex, sw, r1]
        label: "version + KEXINIT"
        color: "#1c7ed6"
        pdu: {proto: SSH version line, Destination port: "22", Text: SSH-2.0-OpenSSH_9.2}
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
router was rebuilt, or someone is in the middle. Accepting a new key the first time is called
**trust on first use**, and it's why careful teams check fingerprints against a list, or use SSH
certificates signed by a team authority.

```show
title: A changed host key
text: alex has logged in to r1 before, so the laptop's known_hosts holds r1's key. Today someone in the path answers instead.
simplifies: The attacker is drawn as a separate box in the path; in real life it could be a compromised switch or a rogue Address Resolution Protocol (ARP) reply.
stage:
  nodes:
    alex: {at: [40, 130], kind: host, label: alex's laptop}
    mitm: {at: [260, 130], kind: host, label: attacker in path}
    r1: {at: [480, 130], label: r1}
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

```show
title: Logging in with a key pair
text: alex's laptop holds the private key; r1 holds only the matching public key.
simplifies: The session identifier and signature are shortened; the real signature covers more fields (RFC 4252 §7).
stage:
  nodes:
    alex: {at: [40, 130], kind: host, label: alex's laptop}
    r1: {at: [420, 130], label: r1}
  links: [alex-r1]
tables:
  "r1: authorized_keys":
    columns: [user, public key]
    rows:
      - [alex, "ssh-ed25519 AAAAC3…"]
simulate:
  - caption: "Inside the encrypted session, alex's laptop signs data that includes this session's unique identifier, with the private key. The key itself never leaves the laptop."
    send:
      - path: [alex, r1]
        label: "user alex + signature"
        color: "#1c7ed6"
        pdu: {proto: SSH userauth request, User: alex, Method: publickey, Signed over: session ID 7f3a…}
        tag: [User, Method]
  - caption: "r1 checks the signature with the stored public key. It matches, so alex is in."
    send:
      - {path: [r1, alex], label: "success", color: "#2b8a3e"}
  - caption: "Someone who recorded that signature can't replay it: the next session has a different identifier, so the old signature no longer fits."
```

**The user proves themselves** with a password or, better, a **key pair**. The private key never
leaves the user's laptop; the router stores only the public key. To log in, the client signs data
that includes this session's unique identifier, and the router checks the signature against the
stored public key (RFC 4252 §7). An eavesdropper learns nothing reusable, and a stolen router
configuration holds no secret that opens other routers.

### Files, the safe way

Engineers copy configurations off routers and software images on to them. The old tools are unsafe:

- The **Trivial File Transfer Protocol** (TFTP) runs on User Datagram Protocol (UDP) port 69. It has
  no login at all.
- The **File Transfer Protocol** (FTP, TCP 21) sends passwords in clear text.

The **Secure Copy Protocol** (SCP) and the **SSH File Transfer Protocol** (SFTP) are just channels
inside an SSH connection. So they inherit its encryption, its host-key check and its key login. Current OpenSSH runs `scp` over the
SFTP protocol underneath.

<details class="deeper"><summary>Going deeper: keys, agents and certificates on network devices</summary>

A key pair has two files. `id_ed25519` is the private key and stays on the laptop, ideally
encrypted with a passphrase. `id_ed25519.pub` is one line, `ssh-ed25519 AAAAC3Nza… alex@laptop`:
the key type, the public key in base64, and a comment. That line is what you paste into a router's
user configuration. Ed25519 keys are short and fast. Keys of the older Rivest-Shamir-Adleman
algorithm (`ssh-rsa`) should be at least 3,072 bits and signed with Secure Hash Algorithm 2 (SHA-2,
`rsa-sha2-256`). The old `ssh-rsa` signature uses SHA-1, and OpenSSH 8.8 and later disable it by
default.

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
door open. **Authentication, Authorisation and Accounting** (AAA) moves three questions to a
central server:

| Question | Name | Example answer |
|---|---|---|
| Who are you? | authentication | "bob, password correct" |
| What may you do? | authorisation | "read-only" |
| What did you do? | accounting | "bob ran `show interface` at 14:02:07 from 192.168.1.10" |

The router is the **client** of the AAA server; the person logging in never talks to the server
directly.

```show
title: One login, three A's
text: bob logs in to r1 over SSH. r1 is the AAA client; it asks the RADIUS server and then reports what bob did.
simplifies: One server and no retries; the shared secret, timers and the password hiding are summarised in the step text.
stage:
  nodes:
    bob: {at: [40, 130], kind: host, label: bob 192.168.1.10}
    r1: {at: [260, 130], label: r1 (AAA client)}
    aaa: {at: [480, 130], kind: host, label: RADIUS server}
  links: [bob-r1, {r1-aaa: UDP}]
simulate:
  - caption: "bob types his user name and password into r1's SSH login. bob never talks to the AAA server himself."
    send:
      - {path: [bob, r1], label: "SSH login: bob", color: "#1c7ed6"}
  - caption: "Authentication: r1 sends an Access-Request to UDP port 1812. The password is hidden with the shared secret; the user name is readable."
    send:
      - path: [r1, aaa]
        label: "Access-Request"
        color: "#1c7ed6"
        pdu: {proto: RADIUS Access-Request, Code: "1", Identifier: "42", User-Name: bob, User-Password: (hidden with secret), NAS-IP-Address: r1's address}
        tag: [Code, User-Name]
  - caption: "Authorisation rides in the same reply: Access-Accept with a role attribute. r1 gives bob read-only rights."
    send:
      - path: [aaa, r1]
        label: "Access-Accept"
        color: "#2b8a3e"
        pdu: {proto: RADIUS Access-Accept, Code: "2", Identifier: "42", Role (VSA 26): read-only, Authenticator: MD5 over reply + secret}
        tag: [Code, Role (VSA 26)]
  - caption: "Accounting: bob runs show interface. r1 reports it to UDP port 1813, so the record lives off the router."
    send:
      - {path: [bob, r1], label: "show interface", color: "#e8590c"}
      - path: [r1, aaa]
        label: "Accounting-Request"
        color: "#1c7ed6"
        at: 0.8
        pdu: {proto: RADIUS Accounting-Request, Code: "4", User-Name: bob, Command: show interface, Time: "14:02:07"}
        tag: [User-Name, Command]
```

### RADIUS

The **Remote Authentication Dial-In User Service** (RADIUS, RFC 2865) runs over UDP: port 1812
for authentication and authorisation together, 1813 for accounting (RFC 2866). Each packet has a
fixed 20-byte head and then **attributes**:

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

```figure
type: header
title: RADIUS attribute format
note: "Layout from RFC 2865 §5."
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

The router and server share a **secret** that never crosses the wire. It does two jobs. It hides
the password: the password is combined, by an exclusive-or, with an MD5 hash of the secret and
the request authenticator. And it proves replies came from the real server. Everything else, the user name included, is readable.

Authorisation arrives in the same Access-Accept, as attributes: a role, a privilege level, a list
of allowed commands. Vendors define their own through **Vendor-Specific Attributes** (type 26,
followed by the vendor's registered number, such as Nokia's 6527).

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

RADIUS runs over UDP, so the client handles loss itself: it resends the same request with the same
Identifier after a timeout of a few seconds, a few times, then marks the server **dead**
and moves to the next server in its list. A dead server is skipped for a while before being
retried. The time a login takes when the first server is down is therefore *retries × timeout*,
which is why short timeouts matter during an outage.

**Accounting** uses Accounting-Request packets with an `Acct-Status-Type` attribute: `1` Start when
a session begins, `3` Interim-Update while it runs, `2` Stop with the session time and counters
when it ends. The server must answer each with an Accounting-Response, or the client resends it.

</details>

RADIUS's weak spot is its age. MD5 is broken for this kind of use. In 2024 the **BlastRADIUS**
attack showed that someone in the path between router and server can forge an Access-Accept. The
fix is a **Message-Authenticator** attribute in every message: a hash-based message authentication
code (HMAC) over the whole packet. The longer-term answer is RADIUS over Transport Layer Security
(TLS), called RadSec (RFC 6614).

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

<details class="deeper"><summary>Going deeper: the TACACS+ packet and its three exchanges</summary>

Every TACACS+ packet starts with a 12-byte header in clear text (RFC 8907 §4.1):

| Field | Size | Meaning |
|---|---|---|
| version | 1 byte | major 0xc, minor 0 or 1 |
| type | 1 byte | `1` authentication, `2` authorisation, `3` accounting |
| seq_no | 1 byte | 1 for the client's first packet, then +1 per packet, both directions |
| flags | 1 byte | `unencrypted` (testing only), `single-connect` (reuse one TCP connection) |
| session_id | 4 bytes | random, the same for every packet of one exchange |
| length | 4 bytes | body length |

The body is combined, by an exclusive-or, with a pad built by chaining MD5 hashes of the session id, the shared key, the
version and the sequence number. A login is a conversation: the server can send `GETUSER`, then
`GETPASS`, then `PASS` or `FAIL`. Authorisation is a separate exchange per request: the router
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
  - caption: "bob types show running-config. Before running it, r1 sends an authorisation request for that exact command over TCP port 49."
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
server just said no. Vendors make different choices here by default, so it's always worth reading
what yours does.

```show
title: Silence versus a reject
text: r1's method list is "the RADIUS server, then local accounts".
simplifies: One server and a single timeout; real lists retry and try several servers in turn.
stage:
  nodes:
    eng: {at: [40, 130], kind: host, label: engineer}
    r1: {at: [260, 130], label: r1}
    aaa: {at: [480, 130], kind: host, label: RADIUS server}
  links: [eng-r1, r1-aaa]
tables:
  "r1: method list":
    columns: [order, method]
    rows:
      - ["1", RADIUS server]
      - ["2", local accounts]
simulate:
  - caption: "The server is down. r1 sends the Access-Request and hears nothing before the timeout."
    send:
      - {path: [r1, aaa], label: "Access-Request", color: "#1c7ed6", drop: "no answer, timeout"}
  - caption: "Silence means 'try the next method': r1 checks its local accounts, and the engineer gets in to fix things."
    ports: {r1:eng: {text: local login ok, tone: ok}}
  - caption: "Next day the server is up and answers Access-Reject for a former employee. A reject is a decision, not silence: falling back to local here would let a local account override the central 'no'."
    ports: {r1:eng: null}
    send:
      - {path: [r1, aaa], label: "Access-Request", color: "#1c7ed6"}
      - {path: [aaa, r1], label: "Access-Reject", color: "#c92a2a", at: 0.8}
```

```quiz
question: "Your security team wants every command approved by the AAA server before it runs. Which protocol fits?"
choices:
  - text: "TACACS+, because authorisation is its own exchange and can be asked per command"
    correct: true
    why: "r1 can ask 'may bob run this?' for each command over the same TCP connection."
  - text: "RADIUS, because it puts authorisation in the Access-Accept"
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
can't keep up, loses lines silently, usually during the incident you most want to read about. TCP
transport (RFC 6587) adds delivery, but a receiver that stops reading makes a device either block
or buffer and drop. Most devices also rate-limit their own logging, so a flapping interface doesn't
drown everything else.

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
  - caption: "No acknowledgement comes back: classic syslog over UDP never retries. If that one packet is lost, the server never knows. TCP or TLS transports fix that."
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
    why: "UDP syslog has no acknowledgement for the router to wait on."
```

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

Polling misses whatever happens between polls, so agents also send **traps** when something
happens: a link down, a power supply failed. A trap's first two values are always `sysUpTime.0`
(when) and `snmpTrapOID.0` (what). A trap is fire-and-forget; an **inform** is acknowledged and
resent until it is.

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

| Version | Access control | Protection |
|---|---|---|
| SNMPv1, v2c | a **community** string, like a shared password | none: the community travels in clear text |
| SNMPv3 | named users (User-based Security Model, USM, RFC 3414) and views of the tree (View-based Access Control Model (VACM), RFC 3415) | `authNoPriv`: signed, replays refused; `authPriv`: signed and encrypted |

Many devices ship with the community `public`, and scanners try it first. Even read-only access
leaks interface names, addresses and neighbours, so v2c belongs only on a protected management
network, and v3 everywhere else.

<details class="deeper"><summary>Going deeper: how SNMPv3 protects a message</summary>

SNMPv3 identifies every agent by an **engine ID**, a unique string usually built from the vendor's
number and a Media Access Control (MAC) or Internet Protocol (IP) address. Keys are not the
password itself. The password is stretched into a key with a hash, then **localised** by hashing it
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
| `authPriv` | the above, and the PDU encrypted | Data Encryption Standard, DES (RFC 3414, obsolete) or Advanced Encryption Standard, AES-128 (RFC 3826) |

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
  - text: "Anyone who can reach it reads interface names, addresses and neighbours, and the community travels in clear text"
    correct: true
    why: "That's a map of the network. v2c belongs on a protected management network; v3 everywhere else."
  - text: "Read-only access lets attackers change the configuration"
    why: "Read-only can't write. The harm is what it reveals."
  - text: "It isn't: public is only a default label"
    why: "Scanners try public first; it's effectively a shared password everyone knows."
```

## After SNMP: models and streaming

SNMP can only show what someone wrote a MIB for, and polling caps how fresh the data is. Modern
routers describe all their configuration and state in **YANG** (Yet Another Next Generation) data
models (RFC 7950). They can also **stream** it. The collector subscribes once, over the gRPC
Network Management Interface (gNMI). Then the router sends updates every few seconds, or the moment
something changes. Paths are readable
(`/interface[name=ethernet-1/1]/statistics/in-octets`), and the same models drive configuration.
SNMP isn't going anywhere, since every tool speaks it, but new automation is built on models.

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

```text
nms# grep -E "now (down|up)" /var/log/remote.log | tail -n 4
04:45:14 from 192.168.2.1: <180>1 2026-12-09T04:45:14.585887+00:00 r1 sr_net_inst_mgr - - -  netinst|2819|2819|00042|W: The interface ethernet-1/1.0 in network-instance default is now down for reason: the subinterface is operationally down
04:45:20 from 192.168.2.1: <181>1 2026-12-09T04:45:20.049838+00:00 r1 sr_chassis_mgr - - -  chassis|2981|2981|00130|N: Interface ethernet-1/1 is now up
04:45:20 from 192.168.2.1: <181>1 2026-12-09T04:45:20.049871+00:00 r1 sr_chassis_mgr - - -  chassis|2981|2981|00131|N: The subinterface ethernet-1/1.0 is now up
04:45:20 from 192.168.2.1: <181>1 2026-12-09T04:45:20.050096+00:00 r1 sr_net_inst_mgr - - -  netinst|2819|2819|00043|N: The interface ethernet-1/1.0 in network-instance default is now up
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
the "up" messages are `<181>`, the same facility at severity notice (5). The `1` after the PRI is the
syslog version (RFC 5424), followed by an exact timestamp, the host name `r1` and the program that
wrote the message. SR Linux repeats the severity as a letter in its own text (`W:`, `N:`).

The SNMP answers name each value by its object identifier. `sysName.0` is `.1.3.6.1.2.1.1.5.0` in
numbers (`-On`); the `.0` marks the single instance of a scalar. `sysUpTime` counts in hundredths of a
second: 3900 is 39 seconds, the time since r1's SNMP agent started when the lab's task turned it on.
The walk shows that interface rows are indexed by `ifIndex`, a number the device chooses, not 1, 2,
3: SR Linux gives the port `ethernet-1/1` index 16382 and its subinterface `ethernet-1/1.0` index 1.
`-c lab-ro` is the community string, sent in clear text, which is the weakness SNMPv3 fixes.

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

- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251), [RFC 4252](https://www.rfc-editor.org/rfc/rfc4252), [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253) ([§7.1, §7.2, §8](https://www.rfc-editor.org/rfc/rfc4253#section-7.1)), [RFC 4254](https://www.rfc-editor.org/rfc/rfc4254): the SSH architecture and its three layers; algorithm negotiation, key derivation, the exchange hash
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865) ([§4.2, §5.2](https://www.rfc-editor.org/rfc/rfc2865#section-5.2)) and [RFC 2866](https://www.rfc-editor.org/rfc/rfc2866) ([§5.1](https://www.rfc-editor.org/rfc/rfc2866#section-5.1)): RADIUS and RADIUS accounting; password hiding, discarding bad replies, Acct-Status-Type
- [RFC 6614](https://www.rfc-editor.org/rfc/rfc6614): RADIUS over TLS
- [BlastRADIUS](https://www.blastradius.fail/): the 2024 attack on RADIUS's MD5 response authenticator
- [RFC 8907](https://www.rfc-editor.org/rfc/rfc8907) ([§4.1](https://www.rfc-editor.org/rfc/rfc8907#section-4.1)): TACACS+; the header and body obfuscation
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424) ([§6](https://www.rfc-editor.org/rfc/rfc5424#section-6)), [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426), [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425), [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587): the syslog message format and its transports (UDP, TLS, TCP)
- [RFC 3411](https://www.rfc-editor.org/rfc/rfc3411), [RFC 3414](https://www.rfc-editor.org/rfc/rfc3414) ([§2.6, §3.2](https://www.rfc-editor.org/rfc/rfc3414#section-2.6)), [RFC 3415](https://www.rfc-editor.org/rfc/rfc3415), [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416): SNMP architecture, USM (with key localisation and the 150-second time window), VACM, and operations (PDUs, GetBulk and the v2 exception values)
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863): the Interfaces MIB and its 64-bit counters
- [RFC 7950](https://www.rfc-editor.org/rfc/rfc7950): YANG 1.1
- [RFC 8731](https://www.rfc-editor.org/rfc/rfc8731): curve25519 key exchange for SSH; [Terrapin](https://terrapin-attack.com/): the 2023 prefix-truncation attack
- [RFC 3826](https://www.rfc-editor.org/rfc/rfc3826) and [RFC 7860](https://www.rfc-editor.org/rfc/rfc7860): AES privacy and SHA-2 authentication for SNMPv3
- [ssh_config(5)](https://man.openbsd.org/ssh_config): default `KexAlgorithms`, `RekeyLimit` (1G–4G depending on the cipher)
- [SR Linux, Security hardening using CPM filters](https://documentation.nokia.com/srlinux/24-7/books/advanced-solutions/security-harden-use-cpm-filters.html): control-plane protection on SR Linux
