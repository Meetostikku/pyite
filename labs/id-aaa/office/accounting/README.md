# Accounting: who was on which port, and ending a session now

## Introduction

**Where the series left off.** `aaa-primer` tells the story of Authentication, Authorization and
Accounting (AAA) and the protocols that carry it. The first four labs of the `aaa-office` series built
the first two A's: who may log in, and what they get. This lab builds the third.

**What accounting is for.** A login log says that someone got in. It doesn't say how long they stayed,
on which port, or when they left, and those are the questions an incident asks. Accounting is the
device's own record of each session: it started, it is still going, it ended. A second tool comes with
it: once you know which session is on which port, the server can ask the device to end that session now,
instead of waiting for the person's next login.

**Where it came from.** Accounting answers the same problem as the Remote Authentication Dial-In User Service (RADIUS) itself.
Its accounting Request for Comments (RFC), RFC 2866, opens with it: modem pools are "a link to the
outside world" and need careful attention to security, authorization and accounting ([RFC 2866
§1](https://www.rfc-editor.org/rfc/rfc2866.html#section-1)). RFC 5176, which describes the vendors' Disconnect and Change of Authorization (CoA) commands, is an Informational RFC of January 2008.
It replaced RFC 3576. Concepts tells why those commands were needed.

**Where this lab fits.** This is the fifth lab of the `aaa-office` series, after
`aaa-office-break-glass`, and it builds the accounting fold of Part 5 of `aaa-primer`. Next,
`aaa-office-eap-tls` replaces the desk password with a certificate.

## Before you start

- `aaa-office-radius-directory`: pc1 logs in at sw1's port eth2 with 802.1X, radius1 checks carol in the
  directory, and her group decides the Virtual LAN (VLAN). This lab starts from the office as
  `aaa-office-break-glass` left it.
- `aaa-primer`, Part 5, the section on Remote Authentication Dial-In User Service (RADIUS) accounting: Start
  and Stop records, and how a server ends a session. Accounting is the third of the three A's:
  Authentication, Authorization and Accounting (AAA). This lab builds it.

**Lab credentials** (lab-only test values): carol `Carol-2026`; the directory's administrator
`cn=admin,dc=harbor,dc=test` with `Admin-2026`. sw1's shared secret with radius1 is `sw1-lab-secret`;
the secret for requests from radius1 to sw1 is `sw1-das-secret`.

## Scenario

A security alert names a laptop's hardware address, seen on the desk network yesterday afternoon. Who was
on that desk port, and from when to when? radius1's log shows logins, not how long they lasted. Today sw1
reports every desk session to radius1 as Remote Authentication Dial-In User Service (RADIUS) accounting,
and you answer the question from the records. Then carol changes groups, and instead of waiting up to an
hour for her next login, radius1 tells sw1 to end her session now.

| Node | Address | Role today |
|---|---|---|
| sw1 | 10.60.1.2 | the desk switch: hostapd, the 802.1X authenticator on eth2 |
| radius1 | 10.60.0.11 | FreeRADIUS 3.2.7: checks the logins, will keep the records |
| pc1 | 10.60.10.10 / 10.60.30.10 | carol's desk, on eth2 |
| ldap1 | 10.60.0.10 | OpenLDAP, the office directory |

## Concepts for this lab

### Accounting: the third A

Authentication says who you are, authorization what you may have. Accounting records what happened: a
session started, is still going, ended. RADIUS carries it in its own packets, Accounting-Request and
Accounting-Response, on User Datagram Protocol (UDP) port 1813 (Request for Comments (RFC) 2866). The
Network Access Server (NAS), here sw1, sends one Accounting-Request per event; the server's
Accounting-Response only says "recorded" (RFC 2866 §2):

| Acct-Status-Type | Sent when | What it adds |
|---|---|---|
| Start (1) | the session begins | who (User-Name), the port, the laptop's Media Access Control (MAC) address, a session id |
| Interim-Update (3) | every few minutes while it lasts | the time and traffic so far |
| Stop (2) | the session ends | Acct-Session-Time, the byte counts, and a reason, Acct-Terminate-Cause |

Every record of one session carries the same **Acct-Session-Id** (RFC 2866 §5.5), so Start, the updates
and Stop belong together. The interval between updates is the NAS's own setting, or one the server sends
in its Access-Accept (Acct-Interim-Interval, RFC 2869 §2.1).

Over UDP, delivery is the client's problem, so the rules make silence mean "send it again". The server MUST
answer only if it stored the record and MUST NOT answer if it couldn't (RFC 2866 §4.1), and the client is
advised to keep sending, with some backoff, until it gets that receipt (RFC 2866 §2).

A resent record can carry Acct-Delay-Time, how many seconds the client has been trying, so the server can
work out roughly when the event really happened (RFC 2866 §5.2).

Interim-Updates have two rules worth knowing when you read them. Their numbers are cumulative, the totals
since the session began, not since the last update. And because a burst of updates could all fall due at
once, for example after many users reconnect together, a NAS MAY add a random delay between the updates of
different sessions ([RFC 2869 §2.1](https://www.rfc-editor.org/rfc/rfc2869.html#section-2.1)).

### Which name the records carry

pc1 logs in with the Extensible Authentication Protocol (EAP) method EAP Tunneled TLS (EAP-TTLS): the name
sw1 sees, the outer identity, is `anonymous`, and `carol` travels only inside the tunnel. A record that says
`anonymous` answers nothing. RFC 2865 §5.1 has the fix: the server may put a User-Name in its Access-Accept,
and then the client "SHOULD use the name returned in the Access-Accept packet in all Accounting-Request
packets for this session". So radius1 has to send the inner name back.

### Where FreeRADIUS keeps the records

FreeRADIUS runs an Accounting-Request through the `accounting` section of the virtual server, as it runs
an Access-Request through `authorize`. radius1's stock section already calls the `detail` module, which
writes each record, attribute by attribute, to one file per client and per day:
`${radacctdir}/<client address>/detail-<date>` (radius1's `mods-available/detail`). A real office often
adds a database (the `sql` module); the detail file is the plain-text record a database is filled from.

### Ending a session now

RADIUS answers when asked: a group change reaches a desk only at its next login (`aaa-office-radius-directory`,
Part 4). RFC 5176 adds requests that go the other way, to the NAS, on UDP port 3799:

| Request | Asks the NAS to | The NAS answers |
|---|---|---|
| Disconnect-Request (40) | end the session now | Disconnect-ACK (41), done, or Disconnect-NAK (42), refused |
| CoA-Request (43), Change of Authorization | change the session's attributes in place | CoA-ACK (44) or CoA-NAK (45) |

The request names the session by attributes the accounting records carry, such as the laptop's MAC
address (Calling-Station-Id) or Acct-Session-Id (RFC 5176 §3). RFC 5176 calls the NAS the Dynamic
Authorization Server (DAS) and the sender the Dynamic Authorization Client. The NAS trusts a request
the way a RADIUS server trusts a client: by its source address and a shared secret.

Why a separate RFC for this? RFC 5176 starts from the gap: RADIUS as RFC 2865 defines it "does not support
unsolicited messages" from the server to the NAS. Several vendors added their own Disconnect and CoA
commands to end sessions or change a user's authorization level, and RFC 5176 describes them ([RFC 5176
§1](https://www.rfc-editor.org/rfc/rfc5176.html#section-1)).

They stayed optional for a NAS, which the designers of Diameter later named as a reason such features are
hard to rely on across a mixed network ([RFC 6733
§1](https://www.rfc-editor.org/rfc/rfc6733.html#section-1)). Check that your switch supports them before you
plan on them.

## Part 1 — Every desk session on record

### The idea

Two changes give radius1 a record of every desk session. On radius1, the desk policy also puts the inner
name, `carol`, into the outer Access-Accept, so sw1 learns who is behind `anonymous`. On sw1, hostapd gets
an accounting server and sends Start, Interim-Update and Stop for each session on eth2.

```show
title: "carol's desk session, as accounting records"
text: "Step through the records sw1 sends for one session on eth2 after Task 1."
simplifies: "The login itself is one step (aaa-office-radius-directory); one Interim-Update stands for one a minute."
scene:
  type: ladder
  from: "aaa-office-accounting Task 1 (hostapd 2.10 on sw1, FreeRADIUS 3.2.7 detail module)"
  parties: [{pc1: "pc1 (carol)"}, {sw1: "sw1 (hostapd)"}, {radius1: "radius1"}]
simulate:
  - caption: "pc1 logs in. radius1's Access-Accept now carries User-Name carol as well as the VLAN."
    send: [{from: pc1, to: sw1, label: "802.1X: anonymous"}, {from: radius1, to: sw1, label: "Accept: carol, VLAN 30"}]
  - caption: "The port opens, and sw1 sends a Start: who, which port, which MAC address, a session id."
    send: [{from: sw1, to: radius1, label: "Accounting-Request: Start"}, {from: radius1, to: sw1, label: "Accounting-Response"}]
    mark: {radius1: "detail file"}
  - caption: "Every 60 seconds while the session lasts, an Interim-Update with the time and bytes so far."
    send: [{from: sw1, to: radius1, label: "Interim-Update"}]
  - caption: "When the session ends, a Stop with its length and the reason."
    send: [{from: sw1, to: radius1, label: "Stop"}]
  - caption: "Outcome: radius1 holds who was on eth2, and from when to when."
```

**Predict.** Without the radius1 half of Task 1, which User-Name would the Start record carry?

**Task 1.** On radius1, send the inner name back in the Access-Accept:

```bash on:radius1
R=/etc/freeradius/3.0; f=$R/sites-available/inner-tunnel
grep -q 'outer.session-state:User-Name' $f || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tupdate outer.session-state {\n\t\t\&User-Name := \&User-Name\n\t}/' $f
sed -n '/^post-auth {/,/^}/p' $f | head -6
freeradius -XC | tail -1
systemctl restart freeradius
```

- `inner-tunnel` handles what is inside pc1's tunnel, so its `User-Name` is `carol`.
- `update outer.session-state { &User-Name := &User-Name }` saves that name in the outer request's state.
  radius1's `default` server copies the session state into the final Access-Accept (`&reply: +=
  &session-state:`, the same line that carries the VLAN attributes).
- `0,/^post-auth \{/` changes only the first `post-auth` line; `grep -q … ||` keeps it from being added
  twice.

On sw1, give hostapd its accounting server, and start it again:

```bash on:sw1
c=/etc/hostapd/sw1.conf
grep -q '^acct_server_addr=' $c || cat >> $c <<'CONF'
acct_server_addr=10.60.0.11
acct_server_port=1813
acct_server_shared_secret=sw1-lab-secret
radius_acct_interim_interval=60
radius_acct_req_attr=87:s:eth2
radius_das_port=3799
radius_das_client=10.60.0.11 sw1-das-secret
CONF
pkill hostapd_cli; pkill hostapd; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd -dd $c > /var/log/hostapd.log 2>&1 &
sleep 1; hostapd_cli -B -i eth2 -a /etc/hostapd/port-auth.sh
```

- `acct_server_*`: where the records go, UDP 1813 on radius1, with sw1's shared secret (hostapd.conf).
- `radius_acct_interim_interval=60`: an Interim-Update every 60 seconds.
- `radius_acct_req_attr=87:s:eth2`: add attribute 87, NAS-Port-Id (RFC 2869 §5.17), as the text `eth2`,
  so each record names the port.
- `radius_das_port=3799`, `radius_das_client=10.60.0.11 sw1-das-secret`: hostapd also listens for RFC
  5176 requests on UDP 3799, only from radius1's address and signed with that secret. Part 3 uses them.
- The last three lines restart hostapd the way sw1 starts it, with its port script. The new hostapd
  knows no session yet: pc1's port stays closed until pc1 logs in again.

Then make pc1 log in again, and read radius1's records:

```bash on:pc1
wpa_cli -i eth1 reauthenticate
```

```bash on:radius1
sleep 3; tail -n 30 /var/log/freeradius/radacct/10.60.1.2/detail-$(date +%Y%m%d)
```

### What happened

hostapd's log on sw1 shows the Access-Accept's new attribute, and what hostapd does with it:

```text
   Attribute 1 (User-Name) length=7
      Value: 'carol'
eth2: STA 02:00:00:00:00:10 IEEE 802.1X: old identity 'anonymous' updated with User-Name from Access-Accept 'carol'
```

and radius1's file holds the session (one record of the lab's capture, an Interim-Update three minutes
in):

```text
Sat Dec 26 06:12:07 2026
	Acct-Status-Type = Interim-Update
	Acct-Authentic = RADIUS
	User-Name = "carol"
	NAS-IP-Address = 10.60.1.2
	NAS-Identifier = "sw1"
	Called-Station-Id = "AA-C1-AB-4B-BF-90:"
	NAS-Port-Type = Wireless-802.11
	Service-Type = Framed-User
	Calling-Station-Id = "02-00-00-00-00-10"
	Connect-Info = "CONNECT 0Mbps 802.11b"
	Acct-Session-Id = "39B086BF68144F1B"
	NAS-Port-Id = "eth2"
	Event-Timestamp = "Dec 26 2026 06:12:07 UTC"
	Acct-Delay-Time = 0
	Acct-Session-Time = 180
	Acct-Unique-Session-Id = "dce3cb47a8b45e967b7962ee923a6d02"
	Timestamp = 1798265527
```

For the prediction: an earlier capture ran sw1's half alone, and its records said `User-Name =
"anonymous"`, the outer identity. Two values are hostapd's defaults, written for wireless access points:
`NAS-Port-Type = Wireless-802.11` and `Connect-Info = "CONNECT 0Mbps 802.11b"` on a wired port. The
records are still right about who, which port and when; for a wired port RFC 2865 (§5.41) has the
NAS-Port-Type `Ethernet` (15). `Acct-Unique-Session-Id` isn't from sw1: radius1's `preacct` section makes
it (`acct_unique`, in the stock `sites-available/default`).

## Part 2 — Who was on eth2, and when

### The idea

The security team's question has three parts, and each has an attribute in the records:

| Question | Attribute |
|---|---|
| which port? | NAS-Port-Id `eth2`, from NAS-IP-Address or the file's folder, `10.60.1.2`, sw1 |
| which laptop, and which person? | Calling-Station-Id, the MAC address; User-Name |
| from when to when? | the time at the top of the Start record, and Acct-Session-Time in the Stop |

One Acct-Session-Id ties a Start to its Stop. `grep` is enough to answer it from the detail file: find the
MAC address, take the session id, list that session's records.

```show
title: "Reading one session out of the detail file"
text: "Step through the three questions and the attribute that answers each."
simplifies: "One Start and one Stop stand for a session's records; the values are placeholders for your own file's."
scene:
  type: table
  from: "aaa-office-accounting Part 2 (RFC 2866 attributes in FreeRADIUS's detail file)"
tables:
  answer:
    columns: [question, attribute]
    rows: []
simulate:
  - caption: "Which laptop? Search the file for its MAC address."
    tables: {answer: {set: [["which laptop", Calling-Station-Id]]}}
  - caption: "Which session? The Acct-Session-Id of that record ties its Start, updates and Stop together."
    tables: {answer: {set: [["which session", Acct-Session-Id]]}}
  - caption: "Who and where: the name radius1 sent back, and the port sw1 added."
    tables: {answer: {set: [["who, where", "User-Name, NAS-Port-Id"]]}}
  - caption: "When: the Start's time, and the Stop's time and Acct-Session-Time."
    tables: {answer: {set: [["when", "record times, Acct-Session-Time"]]}}
    mark: {answer: {when: ok}}
  - caption: "Outcome: one grep for the MAC address, one for the session id, and the question is answered."
```

**Predict.** sw1's hostapd was started again in Task 1. Which record does the file hold before pc1's
first Start?

On radius1, list every desk record from sw1 today, one line each: its time, its type, who, which laptop,
which port and which session:

```bash on:radius1
f=/var/log/freeradius/radacct/10.60.1.2/detail-$(date +%Y%m%d)
awk '/^[A-Z][a-z][a-z] /{t=$0} /Acct-Status-Type/{s=$3} /User-Name/{u=$3} /Calling-Station-Id/{m=$3}
     /Acct-Session-Id/{i=$3} /NAS-Port-Id/{p=$3} /^$/{if (s) print t" | "s" | "u" | "m" | "p" | "i; s=u=m=p=i=""}' $f
```

- A detail file is records separated by blank lines; each record starts with its time on a line of its
  own, then one `Attribute = value` per line.
- The `awk` program remembers the time and the attributes of the record it reads, and at the blank line
  prints them on one line.

### What happened

In the lab's capture, three minutes after Task 1:

```text
Sat Dec 26 06:08:59 2026 | Accounting-On |  |  | "eth2" | "423A50B6968162EB"
Sat Dec 26 06:09:07 2026 | Start | "carol" | "02-00-00-00-00-10" | "eth2" | "39B086BF68144F1B"
Sat Dec 26 06:10:07 2026 | Interim-Update | "carol" | "02-00-00-00-00-10" | "eth2" | "39B086BF68144F1B"
Sat Dec 26 06:11:07 2026 | Interim-Update | "carol" | "02-00-00-00-00-10" | "eth2" | "39B086BF68144F1B"
Sat Dec 26 06:12:07 2026 | Interim-Update | "carol" | "02-00-00-00-00-10" | "eth2" | "39B086BF68144F1B"
```

That answers the prediction: before any session, an **Accounting-On**, Acct-Status-Type 7, which RFC 2866
(§5.1) lets a client send "to mark the start of accounting (for example, upon booting)": sw1's hostapd
has just started. A restart of hostapd also wrote an Accounting-Off just before
it, in an earlier capture. Then carol, on eth2, from 06:09:07, with an update every 60 seconds. One
session id, `39B086BF68144F1B`, ties them. The question "who was on eth2 at 06:10?" has its answer in one
line: carol, laptop 02-00-00-00-00-10.

## Part 3 — Ending a session now

### The idea

carol's contract has turned into a staff job: on ldap1 she moves from contractors to staff. Her open
session keeps VLAN 30 until pc1 logs in again, up to an hour on sw1 (`eap_reauth_period=3600`). To move
her now, radius1 sends sw1 a Disconnect-Request for her laptop's session, and sw1 ends it. Her next
login gets the VLAN her new group gives.

hostapd is the DAS here: since Task 1 it listens on UDP 3799 for radius1 only, with that client's secret
(`radius_das_port`, `radius_das_client` in hostapd.conf). The request comes from `radclient`,
FreeRADIUS's command-line client; radius1 needs no change, `radclient` takes the secret on its command
line.

```show
title: "carol moves to staff: a Disconnect-Request instead of an hour's wait"
text: "Step through the group change, the Disconnect-Request and pc1's next login."
simplifies: "The new login is one step; the EAP round trips and the Accounting Stop and Start are left out."
scene:
  type: ladder
  from: "aaa-office-accounting Task 2 (RFC 5176; hostapd 2.10 DAS; radclient on radius1)"
  parties: [{ldap1: "ldap1"}, {radius1: "radius1"}, {sw1: "sw1 (DAS)"}, {pc1: "pc1"}]
simulate:
  - caption: "On ldap1, carol leaves contractors and joins staff. Nobody is told: pc1 is still in VLAN 30."
    mark: {ldap1: "carol: staff", pc1: {text: "VLAN 30", tone: warn}}
  - caption: "radius1 sends sw1 a Disconnect-Request naming carol's laptop by its MAC address, to UDP 3799."
    send: [{from: radius1, to: sw1, label: "Disconnect-Request: 02-00-00-00-00-10"}]
  - caption: "sw1 finds the session, ends it and answers Disconnect-ACK."
    send: [{from: sw1, to: radius1, label: "Disconnect-ACK", color: "#2b8a3e"}]
  - caption: "pc1's port is closed. Once pc1 logs in again, radius1 reads her groups and answers VLAN 10."
    mark: {pc1: {text: "no VLAN", tone: bad}}
  - caption: "The new login: a fresh session, with its own Start record."
    send: [{from: pc1, to: sw1, label: "802.1X login"}]
    mark: {pc1: {text: "VLAN 10", tone: ok}}
  - caption: "Outcome: the directory change reaches the desk in seconds, not at the next hourly login."
```

**Predict.** After sw1's Disconnect-ACK, does pc1 log in again by itself?

**Task 2.** On ldap1, as the directory's administrator, move carol:

```bash on:ldap1
ldapmodify -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: cn=contractors,ou=groups,dc=harbor,dc=test
changetype: modify
delete: member
member: uid=carol,ou=people,dc=harbor,dc=test

dn: cn=staff,ou=groups,dc=harbor,dc=test
changetype: modify
add: member
member: uid=carol,ou=people,dc=harbor,dc=test
LDIF
```

Then, on radius1, end the session of carol's laptop:

```bash on:radius1
echo 'Calling-Station-Id=02-00-00-00-00-10' | radclient -x -r 1 -t 3 10.60.1.2:3799 disconnect sw1-das-secret
```

- `Calling-Station-Id`: the session to end, by the laptop's MAC address, as the accounting records name it.
- `-x` prints what is sent and received; `-r 1 -t 3` sends once and waits 3 seconds (radclient(1)).
- `10.60.1.2:3799 disconnect`: send a Disconnect-Request to sw1's DAS port.

Look at pc1 for half a minute, then let carol's laptop log in again, and look once more:

```bash on:pc1
wpa_cli -i eth1 status | grep PAE; ping -c 1 -W 1 10.60.10.1; ping -c 1 -W 1 10.60.30.1
wpa_cli -i eth1 reauthenticate; sleep 5
ping -c 1 -W 1 10.60.10.1; ping -c 1 -W 1 10.60.30.1
```

- `reauthenticate` makes wpa_supplicant start a new 802.1X login, as unplugging and plugging the laptop
  in would.

### What happened

In the lab's capture, sw1 answered at once:

```text
Sent Disconnect-Request Id 114 from 0.0.0.0:48775 to 10.60.1.2:3799 length 39
	Calling-Station-Id = "02-00-00-00-00-10"
Received Disconnect-ACK Id 114 from 10.60.1.2:3799 to 10.60.0.11:48775 length 44
	Event-Timestamp = "Dec 26 2026 04:55:08 UTC"
	Message-Authenticator = 0x5f22e4a7cf1e6fa7b09bfab9806db59c
```

hostapd's log on sw1 shows what it did with it (trimmed):

```text
RADIUS DAS: Calling-Station-Id match
RADIUS DAS: Found a matching session 02:00:00:00:00:10 - disconnecting
eth2: AP-STA-DISCONNECTED 02:00:00:00:00:10
```

and radius1's detail file got the session's Stop, `Acct-Session-Time = 179`. hostapd's records on this wired
port carry the session time but no byte counts and no Acct-Terminate-Cause, so the file can't say why a
session ended; the Disconnect's time and radius1's own `radclient` call can.

That answers the prediction: no. For the next 30 seconds pc1 still said
`Supplicant PAE state=AUTHENTICATED`, and neither gateway answered: the switch had closed the port, and the
laptop wasn't told. It only came back with its next login, the `reauthenticate` above, and that login is the
one that reads carol's new group.

A request for a session sw1 doesn't have is refused, with the reason:

```text
Received Disconnect-NAK Id 18 from 10.60.1.2:3799 to 10.60.0.11:60533 length 50
	Error-Cause = Session-Context-Not-Found
```

Error-Cause 503, Session-Context-Not-Found, is one of RFC 5176's reasons (§3.5).

## Summary

- Accounting records what happened: a Start when a session begins, Interim-Updates while it lasts, and a
  Stop when it ends.
- One Acct-Session-Id ties the records of a session together, and an update's numbers are totals since the
  session began.
- The server answers only when it has stored a record, so for the switch silence means send it again.
- With EAP-TTLS the switch sees only the outer name. You made radius1 return the inner name in the
  Access-Accept, and the records then said carol instead of anonymous.
- You answered who was on eth2, and when, from radius1's detail file: the port, the laptop's MAC address,
  the person, the times and the session id are all in the records.
- A Disconnect-Request goes the other way, from the server to the switch, and ends a session now. sw1 trusts
  it by the sender's address and a shared secret.
- Ending the session closed the port, but the laptop wasn't told. carol's new VLAN came with her next login.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Accounting-Request | the packet that carries one record from the NAS to the server, on UDP port 1813 | Accounting: the third A |
| Acct-Status-Type | the attribute that says what a record is: Start, Interim-Update, Stop or Accounting-On | Accounting: the third A |
| Acct-Session-Id | the value that every record of one session carries | Accounting: the third A |
| Acct-Delay-Time | how many seconds the client has been trying to deliver a record | Accounting: the third A |
| Outer identity | the name sw1 sees before the tunnel, here anonymous; the real name travels only inside | Which name the records carry |
| Detail file | FreeRADIUS's plain-text file of records, one per client and per day | Where FreeRADIUS keeps the records |
| Disconnect-Request | a request to the NAS to end a session now | Ending a session now |
| Change of Authorization (CoA) | a request to the NAS to change a session's attributes in place | Ending a session now |
| Dynamic Authorization Server (DAS) | RFC 5176's name for the NAS when it receives these requests | Ending a session now |
| Accounting-On | the record a NAS sends to mark the start of its accounting, for example when it boots | Part 2 — Who was on eth2, and when |

## Verify

```console
labctl check aaa-office-accounting
```

## Security lens

- **Who may end a session.** A Disconnect-Request from anyone who knows `sw1-das-secret` and can send
  from 10.60.0.11 ends a desk's session. Keep the DAS client list to the RADIUS servers, and give it its
  own secret. hostapd can also demand an Event-Timestamp within a time window
  (`radius_das_require_event_timestamp`, `radius_das_time_window`), so an old request captured on the wire
  can't be sent again (RFC 5176 §6.3 on replay protection). The RFC notes the cost: an Event-Timestamp
  check needs loosely synchronized clocks, so sw1 and radius1 would both have to keep good time.
- **Records are evidence.** The detail files say who was where; keep them readable only by FreeRADIUS
  (mode 0600, the stock `permissions` in `mods-available/detail`) and copy them off radius1 before anyone
  could need to change them.
- **Accounting is not protected by EAP.** Accounting-Requests go over plain UDP with the shared secret's
  Message Digest 5 (MD5) authenticator (RFC 2866 §3); move them inside RadSec too where the switch can (RFC 6614).

## Further consideration

1. sw1 sends an Interim-Update every 60 seconds. What would a laptop that is unplugged without a Stop
   look like in the records, and how long until you could tell?
2. A CoA-Request changes a session in place. Which would be kinder to carol, a Disconnect or a CoA that
   moves her VLAN, and what would sw1 need to support the second?

## Reference

- [RFC 2865: RADIUS](https://www.rfc-editor.org/rfc/rfc2865.html): §5.1 User-Name in an Access-Accept, used in
  accounting; NAS-Port-Type values (§5.41)
- [RFC 2866: RADIUS accounting](https://www.rfc-editor.org/rfc/rfc2866.html): §1 modem pools and accounting
  (Introduction),
  §2 keep sending until acknowledged, with backoff, UDP 1813, §4.1 reply only once the record is stored,
  Acct-Status-Type with Accounting-On and Accounting-Off (§5.1), Acct-Delay-Time (§5.2), Acct-Session-Id
  (§5.5)
- [RFC 2869: RADIUS extensions](https://www.rfc-editor.org/rfc/rfc2869.html): Acct-Interim-Interval, cumulative
  interim values and a random delay between sessions (§2.1), NAS-Port-Id (§5.17)
- [RFC 5176: Dynamic authorization extensions to RADIUS](https://www.rfc-editor.org/rfc/rfc5176.html):
  Disconnect and CoA codes 40 to 45, UDP 3799, DAS and Dynamic Authorization Client, session
  identification attributes (§3), Error-Cause (§3.5), replay protection and loose time synchronization
  (§6.3); §1 no unsolicited messages in RFC 2865, vendor extensions, January 2008, obsoletes RFC 3576 (Introduction)
- [RFC 6733: Diameter base protocol](https://www.rfc-editor.org/rfc/rfc6733.html): §1 server-initiated messages
  optional in RADIUS, mandatory in Diameter
- [hostapd.conf (w1.fi)](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): `acct_server_*`,
  `radius_acct_interim_interval`, `radius_acct_req_attr`, `radius_das_*`
- [radclient(1)](https://freeradius.org/radiusd/man/radclient.html): `-x`, `-r`, `-t`, packet types
  `auth`, `acct`, `disconnect`, `coa`
- aaa-office lab files (PYITE, Dec 2026): radius1's stock `mods-available/detail` and
  `sites-available/default`, sw1's `hostapd` configuration and port script
