# RADIUS policy: disable a user, end a live session

## Introduction

**Recap.** `security-access-control-dot1x`, the first lab of this series, told how the Remote
Authentication Dial-In User Service (RADIUS) and 802.1X grew out of dial-up access, and opened pc1's
port after one login.

**The problem.** That decision is made at login. If a laptop is stolen an hour later and the help
desk disables the account, the session already on the port stays open. The switch needs a way to
hear from the server after the login, and that is **Dynamic Authorization**.

**Where it came from.** RADIUS began as question and answer, with the switch always asking, and
vendors built their own commands before a standard described them; Concepts explains why. The
document that describes Dynamic Authorization, Request for Comments (RFC) 5176, was published in January 2008 by Murtaza Chiba, Gopal Dommety and Mark Eklund of Cisco, David
Mitton of a security vendor, and Bernard Aboba of Microsoft. It replaces the earlier RFC 3576
([RFC 5176 §1](https://www.rfc-editor.org/rfc/rfc5176.html#section-1)).

**Where this lab fits.** The second of three labs in the access control series. You read what else
RADIUS can tell a switch, disable a user, and make the server close a running session.
`security-access-control-macsec`, next, protects the frames on the uplink.

## Before you start

- "802.1X: a port that asks who you are", the lab before this one: the three roles, one full login,
  and the static entry that opens pc1's port.
- What a Virtual Local Area Network (VLAN) is and what it means to put a port in one.

## Scenario

pc1 is logged in with 802.1X as `alice`, and its port on sw1 is open. At 9 a.m. alice's laptop
is reported stolen. The help desk disables her account on the Remote Authentication Dial-In User
Service (RADIUS) server. But the thief's session on the port stays open, because the decision was
made at login. In this lab you read what else RADIUS can tell a switch, and disable alice. Then you
make the server reach out and close the session that's already running.

| Node | Role | Address |
|---|---|---|
| `pc1` | supplicant, logged in as alice, Media Access Control (MAC) address `02:00:00:00:00:10` | `192.168.10.10` |
| `sw1` | authenticator; also listens for RADIUS Disconnect-Requests on User Datagram Protocol (UDP) port 3799 | `192.168.10.2` |
| `r1` | router | `192.168.10.1`, `192.168.20.1` |
| `radius` | FreeRADIUS, users `alice` and `bob` | `192.168.20.10` |

All passwords and secrets are lab-local test values.

## Concepts for this lab

### What an Access-Accept can carry

An Access-Accept isn't just "yes". It carries **attributes** that tell the switch how to treat the
session. Every RADIUS packet has the same shape: a short header, then a list of attributes, each a
type, a length and a value.

```figure
type: header
title: A RADIUS packet
note: "Layout from RFC 2865 §3, §5."
fields:
  - {name: Code, bits: 8, highlight: true, about: "1 Access-Request, 2 Access-Accept, 3 Access-Reject, 11 Access-Challenge, 40 Disconnect-Request, 41 Disconnect-ACK, 42 Disconnect-NAK, 43 CoA-Request"}
  - {name: Identifier, short: Id, bits: 8, about: "Matches a reply to its request"}
  - {name: Length, bits: 16, about: "Whole packet, 20 to 4096 bytes"}
  - {name: Authenticator, bits: 128, about: "Random in an Access-Request; in a reply or a Disconnect-Request, a hash over the packet and the shared secret, so the receiver knows it is genuine"}
  - {name: Attributes, bits: 64, highlight: true, about: "Type, length, value, repeated: User-Name, Session-Timeout, Tunnel-Private-Group-Id, EAP-Message..."}
```

The attributes a switch commonly acts on:

| Attribute | Tells the switch | Example |
|---|---|---|
| `Tunnel-Type = VLAN` (13), `Tunnel-Medium-Type = IEEE-802` (6), `Tunnel-Private-Group-Id` | put this port in this VLAN | `"20"` |
| Session-Timeout, Termination-Action = RADIUS-Request | log in again after this many seconds | `3600` |
| Filter-Id, or a vendor's access list attribute | apply this named filter to the port | `"contractors"` |
| Reply-Message | text for the user or the log | `"alice: account disabled"` |

The tunnel attributes for VLANs come from Request for Comments (RFC) 3580.

**Dynamic VLAN assignment** is the big one. The same wall socket puts a staff laptop in the staff
VLAN, a contractor in a contractor VLAN and an unknown device in a guest VLAN. Who logs in decides,
not which socket they use. It's how 802.1X turns into segmentation.

<details class="deeper"><summary>Going deeper: how FreeRADIUS reaches a decision</summary>

The lab's own configuration (`configs/radius.sh`) shows the moving parts:

- **The users file** (`mods-config/files/authorize`) holds each user's password check item and, on
  the indented line below it, the reply attributes. Only `bob` has reply attributes: the three tunnel
  attributes that put him in VLAN 20.
- **The Extensible Authentication Protocol (EAP) module** (`mods-enabled/eap`) sets Protected EAP
  (PEAP) as the default method, with the Microsoft Challenge Handshake Authentication Protocol
  version 2 (MSCHAPv2) as the inner method, and names a second virtual server, `inner-tunnel`, that handles the conversation
  inside the Transport Layer Security (TLS) tunnel.
- **`use_tunneled_reply = yes`** in the PEAP section.

That last line matters because bob's user name and his reply attributes are found by the *inner*
conversation, while the Access-Accept that reaches sw1 belongs to the *outer* one. With
`use_tunneled_reply`, the reply to the switch is taken from the reply to the tunneled request, so
bob's VLAN reaches sw1. FreeRADIUS 4.0 (its development branch) removes this option and does the
same job with policy in the `inner-tunnel` virtual server, so check which form your server version
uses.
</details>

### A decision at login, and how to undo it

The server decides once, when the device logs in, and again at each reauthentication. Change the
user's account afterwards, and nothing happens to the open session until it logs in again. With a
typical reauthentication period, that might be hours away.

```show
title: Changing the policy changes nothing yet
text: Simulated. The server's decision was made at login.
start:
  ports:
    sw1:eth2: {text: "alice · open", tone: warn}
simulate:
  - caption: At 8 a.m. alice logs in. The server accepts, and sw1 opens the port for pc1's MAC address.
    send:
      - {path: [radius, r1, sw1], label: "Access-Accept", color: "#2b8a3e"}
  - caption: At 9 a.m. the help desk disables alice on radius. Nothing is sent anywhere; the switch doesn't know.
    send:
      - {path: [pc1, sw1, r1, radius], label: "traffic still flows", color: "#e8590c"}
  - caption: Only a new login, at reauthentication or after a Disconnect-Request, meets the new policy.
    send:
      - {path: [sw1, r1, radius], label: "Access-Request", color: "#e8590c"}
      - {path: [radius, r1, sw1], label: "Access-Reject", color: "#c92a2a", at: 1.2}
```

**Dynamic Authorization** (RFC 5176) closes that gap. It turns the roles round. The RADIUS server,
or a security tool, sends a request *to* the switch, on UDP port 3799, signed with a shared secret:

- a **Disconnect-Request** ends a session. The switch answers Disconnect-ACK (acknowledgment), or
  Disconnect-NAK (negative acknowledgment) if it can't find the session;
- a **CoA-Request** (Change of Authorization) changes a session's attributes in place, for example
  moving it to a quarantine VLAN.

The request names the session by attributes the switch knows: User-Name, Calling-Station-Id (the
device's MAC address), Acct-Session-Id.

Why wasn't this in RADIUS from the start? Because RADIUS was designed as question and answer, with
the access server always asking. RFC 2865 does not support unsolicited messages from the server to
the access server.

Administrators still needed to end a session in progress, or change a user's authorization
mid-session, so several vendors added their own Disconnect and CoA commands. RFC 5176 describes
those extensions ([RFC 5176 §1](https://www.rfc-editor.org/rfc/rfc5176.html#section-1)). It is an
Informational RFC, documenting what vendors had built rather than a new standard.

The original design also chose UDP, and RFC 2865 explains why in a section of its own. A failed
request has to be retried against a secondary server, so the client keeps its own timers anyway.

A user will wait a few seconds for a login, but not two minutes for the Transmission Control
Protocol's (TCP) reliable delivery. And early single-threaded servers became manageable once each
request could be handed to its own process and answered with one UDP packet
([RFC 2865 §2.4](https://www.rfc-editor.org/rfc/rfc2865.html#section-2.4)).

Dynamic Authorization keeps that model: the Disconnect-Request in Part 2 is one UDP datagram, and if
no answer comes, the sender retransmits it
([RFC 5176 §2.3](https://www.rfc-editor.org/rfc/rfc5176.html#section-2.3)).

```mermaid
sequenceDiagram
  participant P as pc1 (alice's session)
  participant S as sw1 (authenticator, listens on UDP 3799)
  participant R as radius
  Note over R: help desk disables alice
  R->>S: Disconnect-Request: User-Name alice, Calling-Station-Id 02-00-00-00-00-10
  S->>S: find the session, end it, remove the static entry
  S->>R: Disconnect-ACK
  P--xS: frames from 02:00:00:00:00:10 dropped at the locked port
  P->>S: EAPOL: log in again
  S->>R: Access-Request
  R->>S: Access-Reject
```

<details class="deeper"><summary>Going deeper: accounting, session identifiers and CoA in practice</summary>

To target a session the server must know it exists. That's the job of **RADIUS accounting**
(RFC 2866, UDP port 1813): the switch sends an Accounting-Request with Acct-Status-Type Start when a
session begins and Stop when it ends, both carrying the same Acct-Session-Id, which exists "to make
it easy to match start and stop records". A policy server that receives accounting knows which
sessions are live and can name one exactly.

RFC 5176 fills in the rest:

- **Naming the session.** A request can identify it by User-Name, Calling-Station-Id,
  Acct-Session-Id and other session attributes; User-Name and Acct-Session-Id are recommended
  (§3).
- **Who may ask.** The switch picks the shared secret by the request's source address, and silently
  discards requests from sources it doesn't trust (§2.3, §6.1).
- **Replay protection.** Without IP security (IPsec), requests should carry Event-Timestamp (55), and a receiver
  discards stale ones (§6.3).
- **Why it failed.** A NAK carries an Error-Cause; 503 "Session Context Not Found" means no session
  matched (§3.5).
</details>

## Part 1 — Policy on the server

In this Part the RADIUS server, not the switch, decides where a user goes. The login itself is
the Extensible Authentication Protocol (EAP) exchange from `security-access-control-dot1x`. Step
through `bob`'s login carrying a VLAN back to the switch:

```show
title: Dynamic VLAN assignment
text: "On a vendor switch the Access-Accept's VLAN attributes move the port. hostapd's wired driver can't do that on a Linux bridge, so here you read the attributes with radtest. Start the card and run sw1: radtest bob and alice to watch the real request and Access-Accept on the server's link."
live: {link: "r1:eth2", filter: "RADIUS"}
start:
  ports:
    sw1:eth2: {text: "VLAN 10", tone: info}
simulate:
  - caption: bob logs in on pc1's socket. sw1 relays the login as usual.
    send:
      - {from: pc1, to: sw1, label: "EAP: bob", color: "#2b8a3e"}
      - {path: [sw1, r1, radius], label: "Access-Request", color: "#e8590c", at: 0.8}
  - caption: The Access-Accept carries Tunnel-Type VLAN, Tunnel-Medium-Type IEEE-802 and Tunnel-Private-Group-Id 20.
    send:
      - {path: [radius, r1, sw1], label: "Accept: VLAN 20", color: "#2b8a3e", pdu: {proto: RADIUS Access-Accept, User-Name: bob, Tunnel-Type: VLAN (13), Tunnel-Medium: IEEE-802 (6), Tunnel-Group-Id: "20"}}
  - caption: A switch that supports it moves eth2 into VLAN 20 for this session, and bob's traffic leaves sw1 tagged for VLAN 20.
    ports: {sw1:eth2: {text: "VLAN 20 (bob)", tone: ok}}
    send:
      - {path: [pc1, sw1, r1], label: "bob's traffic, VLAN 20", color: "#e8590c"}
```

**Predict.** `radtest` sends a plain Password Authentication Protocol (PAP) login, as sw1, to the
server. What will the reply to bob contain that the reply to alice doesn't?

On sw1, look at what the server sends each user:

```bash on:sw1
radtest bob bob-lab-pass 192.168.20.10 0 lab-radius-secret
radtest alice alice-lab-pass 192.168.20.10 0 lab-radius-secret
```

```vendors
ios-xe:
  cmd: |
    # privileged EXEC: a test login against the RADIUS server group
    test aaa group radius bob bob-lab-pass new-code
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/sec_usr_radcfg/configuration/xe-16-6/sec-usr-radcfg-xe-16-6-book/sec-enhanced-tst-cmd.html
```

```text
Received Access-Accept Id 234 from 192.168.20.10:1812 to 192.168.10.2:44454 length 54
	Message-Authenticator = 0xfac29af12dbf5a46ae19f03da443d5bf
	Tunnel-Type:0 = VLAN
	Tunnel-Medium-Type:0 = IEEE-802
	Tunnel-Private-Group-Id:0 = "20"
Received Access-Accept Id 126 from 192.168.20.10:1812 to 192.168.10.2:40426 length 38
	Message-Authenticator = 0x3db34e4d96878ba7fdc79b7a3e0a8954
```

The policy is in the server's users file, `/etc/raddb/mods-config/files/authorize` on radius: one
entry per user, the check items on the first line (`Cleartext-Password := ...`) and the reply
attributes indented below.

**Task 1.** Disable alice. Replace her password check with `Auth-Type := Reject`, which rejects her
whatever she sends, and give a reason, then restart FreeRADIUS so it reads the file again:

```bash on:radius
cat > /etc/raddb/mods-config/files/authorize <<'CONF'
alice Auth-Type := Reject
      Reply-Message = "alice: account disabled"
bob Cleartext-Password := "bob-lab-pass"
      Tunnel-Type = VLAN, Tunnel-Medium-Type = IEEE-802, Tunnel-Private-Group-Id = "20"
CONF
pkill -x radiusd; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done
radiusd -l /var/log/radius/radius.log
```

The `for` loop waits, for up to 10 seconds, until the old `radiusd` has exited, so the new one does not start while the old one still holds its port or socket.

Run `radtest alice ...` on sw1 again, then **pc1 reaches the server network** in **Tests**.

```text
Received Access-Reject Id 88 from 192.168.20.10:1812 to 192.168.10.2:56751 length 63
	Message-Authenticator = 0xc8b1c7342385bf9d27f67ec111618a49
	Reply-Message = "alice: account disabled"
(0) -: Expected Access-Accept got Access-Reject
3 packets transmitted, 3 received, 0% packet loss, time 2040ms
```

### What happened

The answer to the Predict: bob's Access-Accept carries the three tunnel attributes, VLAN 20;
alice's carries nothing but the Message-Authenticator. Her account had no policy beyond "the
password is right".

After Task 1 the server rejects alice with a reason. But pc1, logged in as alice, still pings the
server network: sw1's static entry for `02:00:00:00:00:10` is still there, and nothing told sw1 to
remove it. That's the gap a stolen laptop lives in.

```quiz
question: "alice's account is disabled on the RADIUS server. Why does pc1 still reach the server network?"
choices:
  - text: "The port was opened at login; the switch doesn't ask the server again until the session reauthenticates or is ended"
    correct: true
    why: "RADIUS answers requests; changing the users file sends nothing to the switch."
  - text: "FreeRADIUS didn't reload the users file"
    why: "radtest shows the new Access-Reject, so the server has the new policy."
  - text: "pc1 cached alice's Access-Accept"
    why: "The supplicant keeps no copy of the server's decision; the switch's static entry is what keeps the port open."
```

## Part 2 — End the session from the server

In this Part the server ends a session that is already up. Step through the Disconnect-Request and what it does to `pc1`:

```show
title: A Disconnect-Request
text: "Simulated, then real in Task 2. The server reaches out to the switch, which closes the port. Start the card before Task 2 to watch the real Disconnect-Request, the ACK and the next login's Access-Reject on the server's link."
live: {link: "r1:eth2", filter: "udp port 3799 or udp port 1812"}
start:
  ports:
    sw1:eth2: {text: "alice · open", tone: warn}
simulate:
  - caption: radius sends a Disconnect-Request to sw1 on UDP 3799, naming alice and pc1's MAC address.
    send:
      - {path: [radius, r1, sw1], label: "Disconnect-Request", color: "#c92a2a", pdu: {proto: RADIUS Disconnect-Request, Code: 40, Id: 171, Destination: "192.168.10.2:3799", User-Name: alice, Calling-Station: 02-00-00-00-00-10}}
  - caption: hostapd finds the matching session, ends it and answers Disconnect-ACK. The action script removes pc1's static entry.
    ports: {sw1:eth2: {text: "locked", tone: ok}}
    send:
      - {path: [sw1, r1, radius], label: "Disconnect-ACK", color: "#2b8a3e", pdu: {proto: RADIUS Disconnect-ACK, Code: 41, Id: 171, Event-Timestamp: Dec 7 2026 04:45:12 UTC}}
  - caption: pc1's traffic now dies at the locked port.
    send:
      - {from: pc1, to: sw1, label: "ping", color: "#e8590c", drop: "locked: no static entry"}
  - caption: When pc1 logs in again, the server rejects alice. The port stays locked.
    send:
      - {from: pc1, to: sw1, label: "EAP: alice", color: "#2b8a3e"}
      - {path: [radius, r1, sw1], label: "Access-Reject", color: "#c92a2a", at: 0.9, pdu: {proto: RADIUS Access-Reject, Code: 3, User-Name: alice, Reply-Message: "alice: account disabled"}}
```

```show
title: The Disconnect-Request in Task 2, message by message
text: "Step through what radclient sent, what sw1 logged, and what pc1 saw next."
simplifies: "r1, which routes between the server and the switch, is left out. The re-login's EAP and RADIUS rounds are drawn as one message each way."
scene:
  type: ladder
  from: "security-access-control-radius-policy, Task 2 (radclient, hostapd.log, wpa_cli)"
  parties: [{pc1: "pc1 · alice"}, {sw1: "sw1 · port guard"}, {radius: "radius · decides"}]
simulate:
  - caption: "radius sends a Disconnect-Request, Id 171, to sw1's UDP port 3799, naming alice and pc1's MAC address. Here the server starts the exchange, the reverse of a login."
    send:
      - from: radius
        to: sw1
        label: "end alice's session (Disconnect-Request)"
        pdu: {proto: RADIUS Disconnect-Request, Destination: "192.168.10.2:3799", Id: "171", User-Name: alice, Calling-Station: 02-00-00-00-00-10}
  - caption: "sw1's hostapd checks both attributes against its sessions. They match the session on eth2, so it ends it: AP-STA-DISCONNECTED, and the action script removes pc1's static entry."
    mark: {sw1: "eth2 locked again"}
  - caption: "sw1 answers Disconnect-ACK with the same Id, 171, so the server knows the session is gone."
    send:
      - from: sw1
        to: radius
        label: "done, ended (Disconnect-ACK)"
        pdu: {proto: RADIUS Disconnect-ACK, Id: "171", Event-Timestamp: "Dec  7 2026 04:45:12 UTC"}
  - caption: "pc1 still says Authorized, because on a wire nobody tells the supplicant. Its pings die at the locked port: 3 sent, 0 received."
    send:
      - {from: pc1, to: sw1, label: "ping ×3: 0 received", drop: "locked"}
  - caption: "pc1 logs in again (wpa_cli reauthenticate). sw1 relays alice's EAP to the server, which now rejects her: radius.log says Login incorrect: [alice]."
    send:
      - {from: pc1, to: sw1, label: "EAP: alice"}
      - {from: sw1, to: radius, label: "is alice allowed? (Access-Request)", at: 0.6}
      - {from: radius, to: sw1, label: "no (Access-Reject)", at: 1.2}
  - caption: "pc1's supplicant goes to HELD, a quiet period of 60 seconds by default before it may try again, which slows password guessing. The port stays locked."
    mark: {pc1: "waiting 60 s (HELD)"}
```

**Predict.** The request names alice *and* pc1's MAC address. What should sw1 answer if alice were
logged in on a different port, with a different MAC address?

sw1 was configured to accept these requests from the server only (`radius_das_client` in
`/etc/hostapd/sw1.conf`, with its own secret, `lab-das-secret`).

**Task 2.** Send the Disconnect-Request from radius with `radclient`:

```bash on:radius
echo 'User-Name = "alice", Calling-Station-Id = "02-00-00-00-00-10"' | radclient -x 192.168.10.2:3799 disconnect lab-das-secret
```

```text
Sent Disconnect-Request Id 171 from 0.0.0.0:57812 to 192.168.10.2:3799 length 46
	User-Name = "alice"
	Calling-Station-Id = "02-00-00-00-00-10"
Received Disconnect-ACK Id 171 from 192.168.10.2:3799 to 192.168.20.10:57812 length 44
	Event-Timestamp = "Dec  7 2026 04:45:12 UTC"
	Message-Authenticator = 0x923d9678e12090d560df14ef497e56cc
```

On sw1, `tail -3 /var/log/port-auth.log` and `grep DAS /var/log/hostapd.log`:

```text
04:45:12 eth2 AP-STA-DISCONNECTED 02:00:00:00:00:10
DAS: Received 46 bytes from 192.168.20.10:57812
RADIUS DAS: Calling-Station-Id match
RADIUS DAS: User-Name match
RADIUS DAS: Found a matching session 02:00:00:00:00:10 - disconnecting
DAS: Reply to 192.168.20.10:57812
```

Then run **pc1 reaches the server network**, and try to log in again on pc1 with `wpa_cli -i eth1
reauthenticate`, then `wpa_cli -i eth1 status`:

```text
3 packets transmitted, 0 received, 100% packet loss, time 2063ms
Supplicant PAE state=HELD
suppPortStatus=Unauthorized
EAP state=FAILURE
```

### What happened

hostapd matched both attributes in the request against its sessions, ended alice's, and answered
Disconnect-ACK. `AP-STA-DISCONNECTED` ran the action script, which deleted the static entry. So the
locked port drops pc1's frames again. The answer to the Predict: a Disconnect-NAK, because no
session matches both. That's why a request names more than the user.

Before the new login, pc1 still said `Authorized`: on a wire, nobody told the supplicant. Its next
login met the new policy, and the server rejected alice (radius.log: `Login incorrect: [alice]`).
The supplicant went to `HELD`, a quiet period before it may try again (60 seconds by default). That
quiet period slows down password guessing.

```quiz
question: "Why does a Disconnect-Request go from the RADIUS server to the switch, the opposite of every other RADIUS exchange?"
choices:
  - text: "The switch holds the session; only it can close the port, so the server has to ask it"
    correct: true
    why: "In RFC 5176 the switch acts as a server for these requests, on UDP port 3799."
  - text: "The switch can't reach the RADIUS server once a session has started"
    why: "The switch can always reach the server; it just has no reason to ask again until reauthentication."
  - text: "It's a reply to the switch's last Access-Request"
    why: "It's a new request started by the server; the switch answers it with ACK or NAK."
```

```quiz
question: "What protects the switch from an attacker on the network sending it Disconnect-Requests to knock users off?"
choices:
  - text: "sw1 only accepts requests from the address it was configured with, signed with that client's shared secret"
    correct: true
    why: "radius_das_client names 192.168.20.10 and its secret; a request from another address, or with a wrong signature, is dropped."
  - text: "Nothing: any host can send them"
    why: "hostapd checks the source address and the request's Authenticator, a hash made with the shared secret, before acting."
  - text: "The request must come from inside a TLS tunnel"
    why: "RADIUS here runs over plain UDP; the shared secret signs it, but nothing encrypts the whole packet."
```

## Summary

- An Access-Accept carries attributes that tell the switch how to treat the session, such as which
  VLAN to use or when to log in again.
- Dynamic VLAN assignment lets the login decide the VLAN, not the wall socket.
- The server decides at login and at each reauthentication. You disabled alice, and her open session
  carried on, because nothing told the switch.
- Dynamic Authorization turns the roles round: the server sends the switch a request to end a session
  or change it.
- A request names the session by more than the user, for example by the device's MAC address, so that
  it hits the right one.
- You sent a Disconnect-Request, the switch closed the port, and the next login met the new policy.
- Disabling an account is not the same as ending its sessions. A leaver or a lost laptop needs both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Attribute | a type, a length and a value in a RADIUS packet | What an Access-Accept can carry |
| Access-Accept, Access-Reject | the server's yes or no to a login | What an Access-Accept can carry |
| Dynamic VLAN assignment | the server puts the port in a VLAN chosen by who logs in | What an Access-Accept can carry |
| Reauthentication | a repeated login during a session, where a new policy takes effect | A decision at login, and how to undo it |
| Dynamic Authorization | requests from the server to the switch about a live session | A decision at login, and how to undo it |
| Disconnect-Request | asks the switch to end a session | A decision at login, and how to undo it |
| CoA-Request | asks the switch to change a session's attributes in place | A decision at login, and how to undo it |
| ACK, NAK | the switch's answers: done, or no such session | A decision at login, and how to undo it |
| Accounting | start and stop records that tell the server which sessions are live | Accounting, session identifiers and CoA in practice (fold) |
| Held | the supplicant's quiet period after a failed login | Part 2 — End the session from the server |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-access-control-radius-policy
```

## Security lens

- Disabling an account is not the same as ending its sessions. Make "disable and disconnect" one
  step in your leaver and lost-device procedures.
- RADIUS secrets protect integrity, not confidentiality: most attributes travel in the clear over
  UDP. Keep RADIUS traffic on a management network, or use RADIUS over Transport Layer Security (TLS), called RadSec (RFC 6614).
- A security tool that can send CoA can quarantine a laptop in seconds, which is also what an
  attacker with its secret could do. Treat that secret like an administrator password.

## Further consideration

1. Your switches reauthenticate every 8 hours. What does a Session-Timeout attribute of 3600 in the
   Access-Accept change, and what does it cost the RADIUS server?
2. A laptop fails its antivirus check after login. Would you send a Disconnect-Request or a
   CoA-Request with a quarantine VLAN, and what does the user see in each case?
3. The help desk disables accounts on the RADIUS server, but the switches only accept
   Disconnect-Requests from one address. Who should send them, and how does that sender learn which
   sessions are live?

## Reference

- [RFC 2865: Remote Authentication Dial In User Service (RADIUS)](https://www.rfc-editor.org/rfc/rfc2865.html): packet format, Session-Timeout, Reply-Message (Concepts)
- [RFC 3580: IEEE 802.1X RADIUS Usage Guidelines](https://www.rfc-editor.org/rfc/rfc3580.html): VLAN assignment with the tunnel attributes (Part 1)
- [RFC 5176: Dynamic Authorization Extensions to RADIUS](https://www.rfc-editor.org/rfc/rfc5176.html): Disconnect-Request, CoA-Request, UDP 3799 (Part 2)
- [FreeRADIUS: users(5)](https://freeradius.org/radiusd/man/users.html): check and reply items, `Auth-Type := Reject` (Part 1)
- [hostapd.conf](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): `radius_das_port`, `radius_das_client` (Part 2)
- [RFC 2866 §3, §5.1, §5.5](https://www.rfc-editor.org/rfc/rfc2866.html): RADIUS accounting port, Start and Stop, Acct-Session-Id (fold)
- FreeRADIUS development branch (v4.0) [`raddb/mods-available/eap`](https://github.com/FreeRADIUS/freeradius-server/blob/master/raddb/mods-available/eap) and [`sites-available/inner-tunnel`](https://github.com/FreeRADIUS/freeradius-server/blob/master/raddb/sites-available/inner-tunnel): `use_tunneled_reply` removed in v4.0, replaced by policy in the inner-tunnel server (fold)
- [RFC 5176 §2.3, §3, §3.5, §6.1, §6.3](https://www.rfc-editor.org/rfc/rfc5176.html): session identification, trusted clients, Error-Cause, Event-Timestamp (fold)
- [RFC 5176 §1](https://www.rfc-editor.org/rfc/rfc5176.html#section-1), Chiba, Dommety, Eklund, Mitton and Aboba, January 2008: no unsolicited server messages in RFC 2865, vendors' Disconnect and CoA commands; obsoletes RFC 3576 (Concepts, Introduction)
- [RFC 2865 §2.4, Why UDP?](https://www.rfc-editor.org/rfc/rfc2865.html#section-2.4): the four reasons RADIUS runs over UDP (Concepts)
- [RFC 6614: TLS Encryption for RADIUS](https://www.rfc-editor.org/rfc/rfc6614.html): RadSec (Security lens)
