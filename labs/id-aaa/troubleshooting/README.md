# AAA troubleshooting

## Introduction

**Where the module left off.** `aaa-primer` tells the story of Authentication, Authorization and
Accounting (AAA): a device asks an AAA server, and the server asks the directory. The six labs of the
`aaa-office` series built that chain for Harbor's office, with the Remote Authentication Dial-In User
Service (RADIUS) for r1 and the desk ports, and the Terminal Access Controller Access-Control System
Plus (TACACS+) for dev1.

**Why troubleshooting AAA is its own skill.** When a login fails, the person sees one short message,
and it is the same whichever link of the chain broke. Each party keeps its own record of what it was
asked and what it answered, so the work is reading those records in order and finding the first party
whose answer is not what the next one expected. Concepts teaches that method, and the tools for each
party.

**Where this lab fits.** This is the last lesson of the AAA module. It uses the method of
`ad-troubleshooting` again, on the office as the `aaa-office` series left it.

## Before you start

- The whole `aaa-office` series: r1's Secure Shell (SSH) logins checked by two Remote Authentication
  Dial-In User Service (RADIUS) servers, radius1 and radius2 (FreeRADIUS), against the Lightweight
  Directory Access Protocol (LDAP) directory on ldap1; 802.1X on sw1's desk port, with the person's group
  choosing the Virtual LAN (VLAN), signed in with Extensible Authentication Protocol Tunneled Transport
  Layer Security (EAP-TTLS) and the Password Authentication Protocol (PAP) inside it; and dev1's logins checked by tacacs1, a Terminal Access Controller
  Access-Control System Plus (TACACS+) server, tac_plus-ng.
- `aaa-primer`: the Authentication, Authorization and Accounting (AAA) server as a translator from
  directory groups to reply attributes.
- `ad-troubleshooting`: the method this lab uses again: who said it, what each side expected, and compare
  with what works.

## Scenario

The Harbor office runs as the `aaa-office` series left it. Three tickets came in this morning:

1. **Ticket 1, alice and bob (network team):** "Since this morning, SSH to r1 with our directory
   passwords just says `Permission denied`. Same password, same as yesterday."
2. **Ticket 2, dave:** "I moved from the staff team to a contractor contract last week, and IT moved me
   to the contractors' group. Since then my laptop (pc1) gets no network at all on its desk port. It
   should be in the contractors' network, VLAN 30."
3. **Ticket 3, alice:** "Neither bob nor I can log in to dev1. Our passwords are right, the directory
   takes them everywhere else."

Each ticket has one cause, on one kind of machine. Find it, fix it there, and change nothing wider than
the ticket needs: no new local accounts, no people moved between groups in the directory, no security
setting lowered. radius1 and radius2 are built alike, and sw1's proxy may send a desk login to either, so
a change you make on one RADIUS server belongs on the other too.

| Node | Role | Address |
|---|---|---|
| `r1` | the router: OpenSSH with pam_radius, asks radius1, then radius2; vtysh for privilege 15, a viewer shell for privilege 1 | 10.60.0.1 |
| `sw1` | the desk switch: hostapd for 802.1X on `eth2`, a local RadSec proxy to radius1 and radius2 | 10.60.1.2 |
| `pc1` | dave's laptop, wpa_supplicant with EAP-TTLS (PAP inside) | VLAN 10: 10.60.10.10, VLAN 30: 10.60.30.10 |
| `radius1`, `radius2` | FreeRADIUS 3.2.7, users and groups from ldap1 | 10.60.0.11, 10.60.0.12 |
| `tacacs1` | tac_plus-ng with `ldapmavis-mt`, users and groups from ldap1 | 10.60.0.13 |
| `ldap1` | OpenLDAP, `dc=harbor,dc=test`, reached as LDAP over TLS (LDAPS) | 10.60.0.10 |
| `dev1` | SR Linux 25.10, logins through tacacs1 | 10.60.0.30 |
| `noc1` | the network team's machine; `try-login USER PASS HOST [CMD\|-]` | 10.60.0.20 |

**Lab credentials** (lab-only test values): alice `Alice-2026` (netadmins, staff), bob `Bob-2026`
(netviewers, staff), dave `Dave-2026`; the directory's administrator `cn=admin,dc=harbor,dc=test`,
`Admin-2026`.

> **What's real here.** FreeRADIUS 3.2.7 and OpenLDAP from Debian 13, pam_radius 3.0.0 on r1,
> tac_plus-ng built from its GitHub source, hostapd 2.10 and SR Linux 25.10, set up as the `aaa-office`
> labs set them up. The tickets were planted when the lab started. One deviation from a real switch:
> hostapd's wired driver can't create VLAN interfaces, so a small port script on sw1 reads the VLAN from
> the Access-Accept in hostapd's log and sets the port's VLAN itself. A real switch does this in its own
> 802.1X code.

## Concepts for this lab

No new mechanism here: a way of working with the ones the series taught.

### Who said it

Every login in this office passes through three parties, and each keeps its own record:

| Party | Takes part in | Where it reports |
|---|---|---|
| the AAA client: r1, sw1, dev1 | asking the server, then acting on the answer | r1: what `try-login` prints; sw1: `/var/log/hostapd.log` and `/var/log/port-auth.log`; dev1: `/var/log/srlinux/debug/sr_aaa_mgr.log` |
| the AAA server: radius1, radius2, tacacs1 | checking the person, choosing the reply | FreeRADIUS: `/var/log/freeradius/radius.log`; tac_plus-ng: `access.log`, `authz.log` and `acct.log` in `/var/log/tac_plus-ng/` |
| the directory: ldap1 | the password (a bind) and the groups | what `ldapsearch` returns for the person and their groups |

The first question for each ticket is which party refused, which one never got asked, and which answered
something other than what the next one expected.

### Three answers, not two

A RADIUS server answers an Access-Request with an Access-Accept or an Access-Reject (RFC 2865, Request for
Comments, §4). A third outcome is no answer at all. RFC 2865 says a server silently discards a request from
a client it has no shared secret for (§3), and a server may drop other requests it can't trust the same
way. The client can't tell why: it only waits, tries again, then gives up or asks the next server
(pam_radius: the next server only when one doesn't respond).

| What the client sees | What it means | Where to read why |
|---|---|---|
| a reject | the server decided no | the server's log: a `Login incorrect` line, with the reason |
| silence | the request never arrived, or was dropped on the server's host or by the daemon without answering | the network first (`tcpdump` on the server), then each layer of the host ("One host, three layers") |
| an accept, wrong result | the server decided yes, but with the wrong reply attributes | the reply itself (hostapd's log prints every attribute), then the server's policy |

`tcpdump -ni eth1 udp port 1812` on a RADIUS server shows whether a request arrives and whether an answer
leaves. That one command splits "the network" from "the server".

### One host, three layers

On a server, a request passes three layers before an answer leaves, and each has its own tool:

| Layer | Sees the request when | Read it with |
|---|---|---|
| the interface | the packet arrives on the wire | `tcpdump -ni eth1 udp port 1812`: it reads packets as the network card hands them up, before the host's packet filter has decided anything |
| the host's packet filter | the kernel decides whether a local program gets the packet | `nft list ruleset` (the Debian servers here use nftables): its rules can accept or silently drop by address and port |
| the daemon | FreeRADIUS reads it from its socket | `radius.log` for decisions; `freeradius -X` for every packet it read and every step it took |

tcpdump seeing a packet proves it reached the host, not that FreeRADIUS got it: tcpdump reads through a
packet socket, which receives raw packets at the device driver level, layer 2 (packet(7)), while the
packet filter's input hook works on packets addressed to the local host after that (nft(8)). Read the layers in order:
the first that doesn't see what the one below saw is where the request stopped.

### Reply attributes, and the policy that sets them

On a RADIUS server, the reply attributes come from a policy: `/etc/freeradius/3.0/policy.d/harbor` on both
radius1 and radius2, written in FreeRADIUS's policy language, unlang. An `if` / `elsif` / `else` chain is
read top to bottom, and the first condition that is true wins; `LDAP-Group == "name"` is true when the
person is a member of the group with that `cn` (FreeRADIUS, rlm_ldap). The desk VLAN travels in three
attributes (RFC 3580 §3.31): `Tunnel-Type` VLAN (13), `Tunnel-Medium-Type` IEEE-802 (6) and
`Tunnel-Private-Group-Id`, the VLAN number as text.

On tacacs1, the same job is done by the `ruleset`: each rule tests `memberof`, the list of group
Distinguished Names (DN) the LDAP back end found for the person, against a pattern, and picks a profile
(tac_plus-ng manual). A login no rule permits is refused, and `access.log` says how far it got.

### Compare with what works

Each ticket has a working twin. Use it:

| Ticket | Twin |
|---|---|
| 1 | the same people, the same RADIUS servers, asked by another client: `radius-probe` on sw1 |
| 2 | another person on the same desk port: a staff member gets VLAN 10 as they should |
| 3 | the directory's own answer for the person, read with `ldapsearch` on ldap1, against what tacacs1 does with it |

Run the same command on both sides of the twin and read the outputs line by line. The first difference
points at the party to look in.

## Part 1 — Ticket 1: alice and bob on r1

### Where it can stop

```show
title: "Where an SSH login to r1 can stop"
text: "Step through what r1 needs before it lets a directory user in, who answers each step, and how to read it."
simplifies: "radius2 is drawn only as the second server; pam_unix's turn after a server is silent is one step."
scene:
  type: table
  from: "aaa-troubleshooting, r1's PAM stack and pam_radius_auth.conf; pam_radius README"
tables:
  "the path":
    columns: [step, answered by, read it with, compare]
    rows: []
simulate:
  - caption: "sshd on r1 hands the password to PAM, and pam_radius sends an Access-Request to radius1."
    tables: {"the path": {set: [[1 request, "r1 (pam_radius)", "try-login from noc1", "-"]]}}
  - caption: "The request crosses the server room. tcpdump on radius1 shows whether it arrives and whether an answer leaves."
    tables: {"the path": {set: [[2 network, "the path to radius1", "tcpdump on radius1", "-"]]}}
  - caption: "radius1 decides: accept, reject, or no answer. Its log names each decision it makes."
    tables: {"the path": {set: [[3 decision, radius1, "radius.log", "radius-probe on sw1"]]}}
  - caption: "If radius1 stays silent, pam_radius tries radius2, and only then lets pam_unix try a local password. alice has none on r1."
    tables: {"the path": {set: [[4 next server, "radius2, then pam_unix", "radius2's radius.log", "-"]]}}
  - caption: "Read the steps in order. The first one whose answer differs from the twin's is the party to look in."
```

### Work it

Reproduce it on `noc1`, as the check does:

```bash on:noc1
try-login alice Alice-2026 r1 "show running-config"
try-login bob Bob-2026 r1 "configure terminal"
```

- alice should see r1's configuration (privilege 15, full vtysh); bob, in netviewers, should see a line
  saying his privilege 1 (viewer) allows only show commands.

Then look at the server's side while you try again. On `radius1`, watch the RADIUS port and read the log:

```bash on:radius1
timeout 20 tcpdump -ni eth1 udp port 1812 &
sleep 2
tail -n 8 /var/log/freeradius/radius.log
```

Run the `try-login` lines on `noc1` while `tcpdump` listens. When the office worked, a login left a line
like this in `radius.log` (here carol's, from sw1, in `aaa-office-radius-directory`):

```text
Thu Dec 24 07:41:27 2026 : Auth: (45)   Login OK: [carol] (from client sw1 port 0 via TLS tunnel)
```

A `Login incorrect` line is a reject, with the reason in parentheses.

**Predict.** If `tcpdump` shows alice's requests arriving from `10.60.0.1` and nothing going back, which
row of the "Three answers" table are you in, and which party is now the one to read?

**Task 1.** Let alice and bob log in to r1 with their directory passwords again. First, the twin: ask
radius1 about alice from another client, sw1, which has its own shared secret:

```bash on:sw1
radius-probe 10.60.0.11 alice Alice-2026
radius-probe 10.60.0.12 alice Alice-2026
```

- `radius-probe SERVER USER PASSWORD` sends one Access-Request with sw1's shared secret and prints the
  server's answer, or that none came within 3 seconds (a lab tool on sw1).

Then compare what each side of r1's RADIUS relationship has configured, what r1 sends and what radius1
expects from r1:

```bash on:r1
cat /etc/pam_radius_auth.conf
grep pam_radius /etc/pam.d/sshd
```

```bash on:radius1
sed -n '/^client r1/,/^}/p' /etc/freeradius/3.0/clients.conf
```

- `pam_radius_auth.conf` has one line per server: address, shared secret, timeout in seconds, tried in
  order (pam_radius README).
- The `sed` line prints radius1's `client r1 { … }` block only.

Then ask the daemon itself what it saw. Stop the service, run FreeRADIUS in debug mode for 20 seconds, and
try alice's login from `noc1` while it runs:

```bash on:radius1
systemctl stop freeradius
timeout 20 freeradius -X | grep -E '^\(|Ready to process|Ignoring|unknown client|Dropping'
systemctl start freeradius
```

- `freeradius -X` is FreeRADIUS in the foreground, printing every packet it receives and every section
  it runs (the "read a debug run" section of `aaa-office-radius-directory`). The `grep` keeps the start-up
  line, every request (`(0)`, `(1)` …) and the lines FreeRADIUS writes when it drops a packet.
- A request that tcpdump showed but debug mode never prints didn't reach the daemon. Look at what sits
  between the two on this host (the "One host, three layers" table).

The outputs are yours to compare, layer by layer and field by field. Fix the cause on the machine that has
it. pam_radius on r1 reads its file at each login; FreeRADIUS reads `clients.conf` when it starts
(`systemctl restart freeradius`); the host's packet filter applies a change at once.

### What happened

When alice sees `hostname r1` in the running configuration and bob gets the viewer's refusal for
`configure terminal`, the ticket is closed. Say which row of the "Three answers" table this was, which
command first showed it, and why radius2 didn't save the day.

## Part 2 — Ticket 2: dave's desk port

### Where it can stop

```show
title: "How dave's port gets its VLAN"
text: "Step through an 802.1X login on sw1's desk port, where each answer comes from, and how to read it."
simplifies: "The EAP-TTLS handshake and the RadSec hop to the server are one step each."
scene:
  type: ladder
  from: "aaa-troubleshooting, pc1, sw1 and radius1 configs; RFC 3580 §3.31; office trial hostapd log"
  parties: [{pc1: "pc1 (dave)"}, {sw1: "sw1 (hostapd)"}, {radius1: "radius1"}, {ldap1: "ldap1"}]
simulate:
  - caption: "pc1 signs in as dave inside an EAP-TTLS tunnel; sw1 relays it to radius1 as RADIUS."
    send: [{from: pc1, to: sw1, label: "EAP-TTLS: dave, password"}, {from: sw1, to: radius1, label: "Access-Request"}]
  - caption: "radius1 checks dave's password with a bind, and asks ldap1 which groups he is in."
    send: [{from: radius1, to: ldap1, label: "bind as dave; groups?"}, {from: ldap1, to: radius1, label: "his groups"}]
  - caption: "The desk policy reads its if / elsif chain top to bottom with those groups; the first true test sets the VLAN."
    mark: {radius1: "policy: first match"}
  - caption: "radius1 answers. An Access-Accept carries Tunnel-Private-Group-Id (hostapd's log prints it in hex: 3130 is the text 10, 3330 is 30); an Access-Reject carries no VLAN."
    send: [{from: radius1, to: sw1, label: "Accept or Reject"}]
  - caption: "On an Accept, sw1's port script puts eth2 in that VLAN and logs it in port-auth.log; on a Reject the port stays closed."
    send: [{from: sw1, to: pc1, label: "EAP Success or Failure"}]
    mark: {pc1: "VLAN ?"}
```

### Work it

On `pc1`, sign in again and see which gateway answers:

```bash on:pc1
wpa_cli -i eth1 reauthenticate
sleep 5
wpa_cli -i eth1 status | grep -E 'PAE|EAP state|Phase2'
ping -c 2 -W 1 10.60.10.1
ping -c 2 -W 1 10.60.30.1
```

- `reauthenticate` makes wpa_supplicant run 802.1X again on the open port. `10.60.10.1` and `10.60.30.1`
  are r1's addresses in VLAN 10 and VLAN 30; r1 answers only in the VLAN the port is in.

A good sign-in reads like this (carol's, in the office series):

```text
Supplicant PAE state=AUTHENTICATED
EAP state=SUCCESS
EAP-TTLSv0 Phase2 method=PAP
```

Then follow the answer back. On `sw1`, read what the port script did and what the Accept carried:

```bash on:sw1
tail -n 4 /var/log/port-auth.log
grep -A 12 'code=2 (Access-Accept)' /var/log/hostapd.log | grep -A 1 'Attribute 8[1]\|Attribute 6[45]' | tail -n 6
```

In the office series, an Accept for VLAN 10 carried:

```text
   Attribute 64 (Tunnel-Type) length=6
      Value: 0000000d
   Attribute 65 (Tunnel-Medium-Type) length=6
      Value: 00000006
   Attribute 81 (Tunnel-Private-Group-Id) length=4
      Value: 3130
```

`0d` is 13, VLAN; `06` is 6, IEEE-802; `31 30` are the characters `1` and `0` (RFC 3580 §3.31).

**Predict.** pc1 gets no network at all. Which of the three answers ("Three answers, not two") would
explain that, and which party's log tells you which one it was?

**Task 2.** Put pc1, signed in as dave, in the contractors' VLAN 30. Ask the directory which groups dave
is in, then read the desk policy with those groups in mind, line by line:

```bash on:ldap1
ldapsearch -LLL -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 \
  -b ou=groups,dc=harbor,dc=test '(member=uid=dave,ou=people,dc=harbor,dc=test)' cn
```

```bash on:radius1
sed -n '/^harbor_desk_vlan/,/^}/p' /etc/freeradius/3.0/policy.d/harbor
tail -n 4 /var/log/freeradius/radius.log
```

- `-D … -w …` binds as the directory's administrator; the filter finds the groups that list dave as a
  `member`, and `cn` prints only their names.
- The `sed` line prints the desk policy, `harbor_desk_vlan`, only.

The outputs are yours to compare. Fix the cause where it is. After a change on a RADIUS server,
`systemctl restart freeradius` there, then run the `pc1` block again.

### What happened

When `10.60.30.1` answers pc1 and `10.60.10.1` doesn't, the ticket is closed. Say which party refused dave,
which comparison showed it, and why another person on the same port was not affected.

## Part 3 — Ticket 3: alice and bob on dev1

### Where it can stop

```show
title: "How far a login to dev1 gets"
text: "Step through a dev1 login and the log line each stage of tacacs1 leaves."
simplifies: "The LDAP searches are one step; the log lines are the office series' healthy ones."
scene:
  type: table
  from: "aaa-office-tacacs T9 trial logs on tacacs1 (tac_plus-ng 5c1a5bcd); aaa-troubleshooting configs"
tables:
  "a login":
    columns: [stage, done by, healthy log line, compare]
    rows: []
simulate:
  - caption: "dev1 sends the name and password to tacacs1 on TCP port 49; tac_plus-ng knows dev1 by address and key."
    tables: {"a login": {set: [[1 device, tacacs1, "(none: a known device)", "-"]]}}
  - caption: "ldapmavis-mt checks the password with a bind and fetches the person's groups as DNs."
    tables: {"a login": {set: [[2 directory, "tacacs1 → ldap1", "-", "ldapsearch on ldap1"]]}}
  - caption: "The ruleset tests memberof and picks a profile. access.log: shell login succeeded, or denied by ACL."
    tables: {"a login": {set: [[3 ruleset, tacacs1, "shell login succeeded", "the ruleset's patterns"]]}}
  - caption: "dev1 asks for a shell and gets the profile's priv-lvl. authz.log names the profile: netadmin permit shell."
    tables: {"a login": {set: [[4 profile, tacacs1, "netadmin permit shell", "-"]]}}
  - caption: "Read the stages in order: the last line tacacs1 wrote for a login tells you which stage stopped it."
```

### Work it

Reproduce it on `noc1`:

```bash on:noc1
try-login alice Alice-2026 dev1 "show version"
try-login bob Bob-2026 dev1 "show version"
```

Then read tacacs1's view of those two logins:

```bash on:tacacs1
tail -n 4 /var/log/tac_plus-ng/access.log
tail -n 4 /var/log/tac_plus-ng/authz.log
```

When the office worked, the same logins left these lines (from `aaa-office-tacacs`):

```text
2026-12-24 07:48:43 +0000 10.60.0.30	alice	ssh	10.60.0.20	shell login succeeded
2026-12-24 07:49:27 +0000 10.60.0.30	alice	ssh	10.60.0.20	netadmin	permit	shell
```

And a person in no network group, carol, left:

```text
2026-12-24 07:50:17 +0000 10.60.0.30	carol	ssh	10.60.0.20	shell login denied by ACL
```

**Predict.** If alice's line today looks like carol's, which stages of the card did her login pass, and
which party gave tacacs1 the data the last stage tested?

**Task 3.** Let alice change dev1's configuration and bob look at it again. Ask the directory for alice's
groups, and read what the ruleset compares them with:

```bash on:ldap1
ldapsearch -LLL -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 \
  -b dc=harbor,dc=test '(member=uid=alice,ou=people,dc=harbor,dc=test)' dn
```

```bash on:tacacs1
sed -n '/ruleset {/,$p' /etc/tac_plus-ng/tac_plus-ng.cfg
```

- `dn` prints each group's full DN: the form `ldapmavis-mt` hands to the ruleset as `memberof`.
- `=~ /…/` in a rule is a regular expression match; `^` anchors it at the start of the value.

The outputs are yours to compare. After a change to tacacs1's file, check it and restart tac_plus-ng:

```bash on:tacacs1
/usr/local/sbin/tac_plus-ng -P /etc/tac_plus-ng/tac_plus-ng.cfg && echo config ok
pkill -x tac_plus-ng; for i in $(seq 50); do pgrep -x tac_plus-ng >/dev/null || break; sleep 0.2; done; /usr/local/sbin/tac_plus-ng /etc/tac_plus-ng/tac_plus-ng.cfg
```

- `-P` only parses the file: it checks syntax, not intent.

Then try alice's change and bob's look from `noc1`:

```bash on:noc1
printf 'enter candidate\nset / interface ethernet-1/1 description "server room (sw2)"\ncommit now\n' | try-login alice Alice-2026 dev1 -
try-login bob Bob-2026 dev1 "show version"
```

### What happened

When alice's commit ends with `All changes have been committed` and bob sees dev1's `Hostname`, the
ticket is closed. Say which stage of the card stopped them, and which two values you compared to see it.

## Summary

- Every login in this office passes through three parties, the AAA client, the AAA server and the directory,
  and each keeps its own record.
- The first question is which party refused, which one never got asked, and which answered something other
  than what the next one expected.
- A RADIUS client can see three outcomes, not two: a reject, silence, or an accept with the wrong result.
  Each one sends you to a different place to read why.
- A reject comes with a reason in the server's log. Silence comes with none, and the client can't tell why
  nothing came back.
- Inside a server, read the layers in order; the first that doesn't see what the one before it saw is where
  the request stopped.
- Something that works is the best reference: run the same command on both and look for the first
  difference.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| AAA client | the device that asks the server and acts on the answer: r1, sw1 or dev1 | Who said it |
| AAA server | the server that checks the person and chooses the reply: radius1, radius2 or tacacs1 | Who said it |
| Directory | ldap1, which holds the passwords and the groups | Who said it |
| Reject | the server decided no, and its log says why | Three answers, not two |
| Silence | no answer at all; the client waits, tries again, then gives up or asks the next server | Three answers, not two |
| Daemon | the server program itself, here FreeRADIUS, which reads requests from its socket | One host, three layers |
| Reply attributes | the values in an accept that tell the device what to do, set by a policy on the server | Reply attributes, and the policy that sets them |
| Working twin | a similar login that works, to compare line by line with the one that fails | Compare with what works |

## Verify

```console
labctl check aaa-troubleshooting
```

## Security lens

- **Fix the machine that has the fault.** Each ticket could be made to go away with a wider change: a
  local account on r1 or dev1, a looser policy, a group moved in the directory. Each would hide the cause
  and open a door.
- **Silence is a symptom.** A RADIUS server that drops requests looks, from the client, the same as one
  that is down. Alert on the client's "no server answered" lines and on the server's dropped-packet lines.
- **Default deny.** When no rule or policy branch matches a person, the safe result is a refusal, not
  the nearest grant. Read every policy's last branch with that in mind.
- **Logs are the audit trail.** radius.log, hostapd's log and tac_plus-ng's logs say who asked whom and
  what they said; read them before you change anything, and record what you changed.

## Further consideration

1. Ticket 1 hit everyone on r1, Ticket 2 one person, Ticket 3 everyone on one device. What does the number
   of people a fault affects tell you, before you read any log, about where to look first?
2. Which of the three faults would a change review have caught, and which only a test login after the
   change? What would you run after every change to an AAA server?
3. Ticket 2 locked dave out for a week after a routine group move. What test, run after every change
   to the directory's groups or to a RADIUS policy, would have caught it the same day?

## Reference

- [RFC 2865: RADIUS](https://www.rfc-editor.org/rfc/rfc2865.html): §3 silently discarding requests from unknown
  clients, §4 Access-Accept and Access-Reject
- [RFC 3580: IEEE 802.1X RADIUS usage guidelines](https://www.rfc-editor.org/rfc/rfc3580.html): §3.31 VLAN
  assignment with Tunnel-Type, Tunnel-Medium-Type and Tunnel-Private-Group-ID
- [RFC 8907: TACACS+](https://www.rfc-editor.org/rfc/rfc8907.html): §3.4 TCP port 49, §5 and §6 authentication
  and authorization
- [FreeRADIUS 3.2: LDAP authentication](https://freeradius.org/documentation/freeradius-server/3.2.8/concepts/modules/ldap/authentication.html):
  checking the password with a bind, groups from the directory
- [FreeRADIUS 3.2 documentation](https://freeradius.org/documentation/freeradius-server/3.2.8/): unlang
  `if` / `elsif` / `else`, `LDAP-Group`
- [pam_radius](https://github.com/FreeRADIUS/pam_radius): `pam_radius_auth.conf`, servers tried in order,
  the next server only when one doesn't respond
- [tac_plus-ng manual](https://github.com/MarcJHuber/event-driven-servers/blob/master/tac_plus-ng/doc/manual.xml):
  `ruleset`, `memberof`, the LDAP back-ends' group searches, `-P`, "Denied by ACL"
- [hostapd](https://w1.fi/hostapd/): the 802.1X authenticator on sw1
- [packet(7)](https://man7.org/linux/man-pages/man7/packet.7.html): packet sockets, as tcpdump uses them,
  receive at the device driver level
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): tables, chains, the input hook,
  `nft list ruleset`
- [FreeRADIUS: debugging with radiusd -X](https://wiki.freeradius.org/radiusd-X): reading the debug output
- [Nokia SR Linux 25.10: Securing access](https://documentation.nokia.com/srlinux/25-10/books/config-basics/secur-access.html):
  TACACS+ server groups and priv-lvl to role mapping on dev1
- aaa-office lab files and hand trials (PYITE, Dec 2026): the healthy log lines shown in each Part
