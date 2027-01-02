# Break glass: one local account for when every server is gone

## Introduction

**Where the series left off.** `aaa-primer` tells the story of central Authentication, Authorization
and Accounting (AAA): every login checked in one place, against the office directory. In
`aaa-office-tacacs`, dev1 started sending every Secure Shell (SSH) login to tacacs1, a Terminal Access
Controller Access-Control System Plus (TACACS+) server.

**The problem: the one place can be gone.** Central logins have a price. When the AAA servers are down,
or the network to them is, nobody from the directory can log in, and that includes the people who would
fix it. The answer this lab builds is one account on the device itself, for that day only. The risk is
the other way round: a local account is a password no directory can lock, and if it works on a normal day it is a way
around every "no" the directory gives.

**Where the idea comes from.** The National Institute of Standards and Technology (NIST) control catalog
names such an account. Its account management control separates emergency accounts, made for an urgent
need and removed or disabled after a set time, from local logon accounts used when network resources are
unavailable, which it notes may also be known as accounts of last resort ([NIST Special Publication (SP) 800-53 rev.
5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), AC-2). dev1's break-glass account is the second
kind, and Concepts explains the four rules that keep it safe.

**Where this lab fits.** This is the fourth lab of the `aaa-office` series, and it builds Part 7 of
`aaa-primer`. Next, `aaa-office-accounting` turns to the third A, the record of who was on which desk
port.

## Before you start

- `aaa-primer`, Part 7: what a break-glass account is, and why it should work only when no
  Authentication, Authorization and Accounting (AAA) server answers. This lab builds that design on dev1.
- `aaa-office-tacacs`: dev1 sends every Secure Shell (SSH) login to tacacs1, a Terminal Access Controller Access-Control
  System Plus (TACACS+) server that checks the office directory, and records every command there.

**Lab credentials** (lab-only test values): alice `Alice-2026` (netadmins in the directory). The
emergency account `emergency`, password `Glass-Break-2026-Harbor`, and after Task 4
`Glass-Break-2027-Harbor`. SR Linux's two factory accounts, `admin` and `linuxadmin`, both with the
factory password `NokiaSrl1!`, and the new ones you give them, `Admin-Rotated-2026-Harbor` and
`Linuxadmin-Rotated-2026-Harbor`. A real emergency
password is long, random and kept offline, sealed, never in a workbook.

## Scenario

dev1 now asks tacacs1 for every login. That is good on a normal day and a problem on a bad one: if tacacs1
is down, or the network to it is, nobody from the directory can log in to fix it. Today you give dev1 one
local account for that day, and only for that day. You retire the factory password, make sure a "no"
from tacacs1 never falls through to a local account, and make every use of the emergency account raise an
alert on noc1. Then you stop tacacs1 and watch who still gets in.

| Node | Role today | Address |
|---|---|---|
| `dev1` | SR Linux 25.10; logins go to tacacs1 first, then dev1's own accounts | 10.60.0.30 |
| `tacacs1` | tac_plus-ng, checking passwords and groups in ldap1 | 10.60.0.13 |
| `ldap1` | OpenLDAP, the office directory | 10.60.0.10 |
| `noc1` | the network team's machine; it will collect dev1's logs | 10.60.0.20 |

## Concepts for this lab

### Accounts of last resort

The National Institute of Standards and Technology (NIST) control catalog has a name for this kind of
account. Its account management control, AC-2, separates two things that are easy to mix up (NIST Special
Publication (SP) 800-53 rev. 5, AC-2 discussion and AC-2(2)):

- **Emergency and temporary accounts**: made for an urgent need and removed or disabled after a set time.
- **Local logon accounts used "when network resources are unavailable"**, which NIST notes "may also be
  known as accounts of last resort". They stay on the device for years and are used rarely.

dev1's break-glass account is the second kind. The design has four rules, each one a task or a habit:

| Rule | Why |
|---|---|
| one local account meant for outages, and no factory password left on the others | every local account is a password no directory can lock |
| it works only when no server answers | otherwise it is a way around the directory's "no" |
| every use raises an alert | a quiet emergency login looks the same as a stolen password |
| the password is changed after use | once typed, it is no longer a sealed secret |

### Two kinds of failure

A login can fail at the AAA server in two different ways, and the device must treat them differently:

- **The server says no.** tacacs1 answered: wrong password, or nobody it knows. That is a decision.
- **No server answers.** dev1 waits the server group's `timeout` (3 seconds in this lab) and hears nothing,
  or the connection is refused. There is no decision to respect.

SR Linux walks its `authentication-method` list in order, `[ tac local ]` here. When no server in a group
answers, it moves on to the next method (Nokia SR Linux 25.10, Securing access). What it does after a
reject depends on one setting, `system aaa authentication exit-on-reject`. dev1's own data model,
`srl_nokia-aaa.yang` in `/opt/srlinux/models`, gives it `default "false"`. Its description: with the
setting on, a reject from any server ends the attempt and no further method is tried; by default, dev1
goes on trying methods until one accepts the person or none are left.

### Syslog to a central machine

Syslog is the standard way to send log lines to another machine (Request for Comments (RFC) 5424), usually
over the User Datagram Protocol (UDP) to port 514 (RFC 5426). RFC 5425 carries it inside Transport Layer
Security (TLS) instead; this lab uses UDP.

Each line carries a **facility**, the kind of program it comes from, and a **severity**, how serious it is.
SR Linux sends its own subsystems' messages, the AAA manager's among them, with facility `local6` by
default; `auth` is for security messages without secrets (Nokia SR Linux 25.10, Logging).

The plain UDP transport has weaknesses, and its RFC lists them: lost datagrams are neither detected nor
resent, and a receiver can't tell whether a message really came from the sender it names, so anyone can
forge one ([RFC 5426 §4.1, §5.1](https://www.rfc-editor.org/rfc/rfc5426.html#section-5.1)). For a
break-glass alert that matters both ways: a lost line is a missed alert, and a forged one is a false alarm.

On noc1, rsyslog receives them. Three pieces of its configuration do the work (rsyslog documentation):
`imudp`, the input that listens on a UDP port; a `ruleset`, the steps applied to every line from that
input; and `omfile`, the action that writes a line to a file.

<details class="deeper"><summary>Going deeper: where syslog came from</summary>

Syslog is older than its standard. It was first developed on the University of California's Berkeley
Software Distribution (BSD), and RFC 3164 (August 2001) only described its "observed behavior" ([RFC
3164](https://www.rfc-editor.org/rfc/rfc3164.html), Abstract).

RFC 5424 (March 2009) replaced it with a layered design that separates the message format from the
transport, so that reliable and secure transports could be defined once on top of it ([RFC 5424
§1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1)). The plain UDP transport keeps the old
weaknesses.

</details>

## Part 1 — One local account, and the factory one retired

### The idea

dev1 came with two local accounts, both with the password printed in Nokia's documentation, `NokiaSrl1!`
(Securing access): `admin`, the administrator of the command-line interface (CLI), and `linuxadmin`, a Linux user with `sudo` to root.
Nokia recommends changing the default password "as soon as possible". Anyone who has read that page can
try it, and in this lab's capture both worked from noc1 before Task 1:

```text
linuxadmin@dev1: 693 ms: linuxadmin
admin@dev1: 10809 ms: Hostname             : dev1
uid=1001(linuxadmin) gid=1001(linuxadmin) groups=1001(linuxadmin),106(tss),112(wireshark),991(ssh_keys),993(gpio),997(ntwkadmin),1002(srlinux)
sudo-ok
```

The first two lines are `whoami` as linuxadmin and `show version` as admin. The last two are linuxadmin
running `id; sudo -n true && echo sudo-ok`: root on dev1, with the password from a public manual.

You give both accounts new passwords and create `emergency`, the one account meant for an outage, with the
netadmin role so that it can repair dev1.

```show
title: "dev1's local accounts, before and after Task 1"
text: "Step through the changes to dev1's own accounts: two new passwords and one new account."
simplifies: "Only dev1's local accounts are drawn; directory users never appear in this table."
scene:
  type: table
  from: "aaa-office-break-glass, solution/task1 for dev1; Nokia SR Linux 25.10, Securing access"
tables:
  "dev1 local accounts":
    columns: [account, password, role]
    rows:
      - [admin, "factory: NokiaSrl1!", built-in]
      - [linuxadmin, "factory: NokiaSrl1!", "Linux user, sudo"]
simulate:
  - caption: "Before: two factory accounts with the password from Nokia's documentation; linuxadmin can become root."
    mark: {"dev1 local accounts": {admin: bad, linuxadmin: bad}}
  - caption: "You set new passwords for both. The documented one no longer works for either."
    tables: {"dev1 local accounts": {set: [[admin, "rotated", built-in], [linuxadmin, "rotated", "Linux user, sudo"]]}}
    mark: {"dev1 local accounts": {admin: ok, linuxadmin: ok}}
  - caption: "You add emergency with the netadmin role: the one account for the day tacacs1 can't answer."
    tables: {"dev1 local accounts": {set: [[emergency, "long, kept offline", netadmin]]}}
    mark: {"dev1 local accounts": {emergency: warn}}
  - caption: "Outcome: three local passwords, none written in a public manual. Only emergency is meant to be used."
```

**Predict.** After Task 1, tacacs1 is still up and knows nobody called `emergency`. Will
`try-login emergency …` get in to dev1?

**Task 1.** On `dev1`, create the emergency account and rotate the factory password:

```on:dev1
enter candidate
set / system aaa authentication user emergency password Glass-Break-2026-Harbor
set / system aaa authentication user emergency role [ netadmin ]
set / system aaa authentication admin-user password Admin-Rotated-2026-Harbor
set / system aaa authentication linuxadmin-user password Linuxadmin-Rotated-2026-Harbor
commit now
```

- `user emergency password …`: a local user; SR Linux stores the password hashed, as `info` shows.
- `role [ netadmin ]`: a list of roles; netadmin is the role from `aaa-office-tacacs` that may write. A
  local user without a role may use only the CLI plugins (Nokia, Securing access).
- `admin-user password`: the built-in `admin` account's password.
- `linuxadmin-user password`: the Linux account's password (Nokia, Securing access).

Then, from `noc1`, try the factory password, read the new account as alice, and try the emergency account
with tacacs1 up:

```bash on:noc1
try-login admin 'NokiaSrl1!' dev1 "show version"
try-login linuxadmin 'NokiaSrl1!' dev1 whoami
try-login alice Alice-2026 dev1 "info from running /system aaa authentication user emergency role"
try-login emergency Glass-Break-2026-Harbor dev1 "show version"
```

- The single quotes keep the shell from reading `!` in the factory password.

### What happened

Both factory passwords are refused now:

```text
linuxadmin@dev1: Permission denied (publickey,password,keyboard-interactive).
admin@dev1: Permission denied (publickey,password,keyboard-interactive).
```

alice's `info` shows the emergency user with role netadmin. And the emergency account, with tacacs1 up,
gets in (`show version`, trimmed):

```text
Hostname             : dev1
```

That answers the predict question, and it is the reason for Part 2. tacacs1 answered: it has never heard
of `emergency`, so it said no. dev1 then tried the next method, `local`, and the local password worked.
That is `exit-on-reject false`, the default: a "no" from the directory's server falls through to a local
account.

```quiz
question: "Why does the emergency account get the netadmin role rather than netviewer?"
choices:
  - text: "It is used when something must be fixed and nobody from the directory can log in"
    correct: true
    why: "An account of last resort that can only look can't repair the outage it exists for."
  - text: "Local accounts must have the highest role"
    why: "A local account can have any role, or none; this is a design choice."
  - text: "netviewer works only for directory users"
    why: "A role is a role; a local user can hold netviewer too."
```

## Part 2 — Only when no server answers

### The idea

A reject is a decision by the directory: this person, this password, no. If dev1 then tried its local
accounts, a person refused by the directory could try again with a local password, or guess one. So dev1
should stop at a reject, and go on to `local` only when no server answers at all. That is one setting.

```show
title: "A login to dev1: rejected, or unanswered"
text: "Step through the emergency account's login twice: once with tacacs1 answering, once with it stopped."
simplifies: "The TACACS+ authentication exchange is one message each way. The timeout is dev1's configured 3 s, not a measurement."
scene:
  type: ladder
  from: "aaa-office-break-glass capture, Dec 24: dev1 config (timeout 3, [ tac local ], exit-on-reject)"
  parties: [{noc1: "noc1"}, {dev1: "dev1 (SR Linux)"}, {tacacs1: "tacacs1"}]
simulate:
  - caption: "tacacs1 up. The emergency account logs in from noc1, and dev1 asks tacacs1 first."
    send: [{from: noc1, to: dev1, label: "SSH: emergency, password"}, {from: dev1, to: tacacs1, label: "authentication: emergency"}]
  - caption: "tacacs1 doesn't know emergency and says no. With exit-on-reject true, dev1 stops here and never tries local."
    send: [{from: tacacs1, to: dev1, label: "fail"}, {from: dev1, to: noc1, label: "Permission denied"}]
    mark: {dev1: {text: "reject: stop", tone: bad}}
  - caption: "tacacs1 stopped. dev1 asks, and no server answers: nothing listens on TCP port 49."
    send: [{from: noc1, to: dev1, label: "SSH: emergency, password"}, {from: dev1, to: tacacs1, label: "authentication: emergency", drop: "nobody listens"}]
    mark: {dev1: {text: "no answer", tone: warn}}
  - caption: "No server in the group answered, so dev1 moves to the next method, local, and checks the emergency password itself."
    send: [{from: dev1, to: noc1, label: "logged in (netadmin)"}]
    mark: {dev1: {text: "local: ok", tone: ok}}
  - caption: "Outcome: the local account works only in an outage. alice, who exists only in the directory, can't log in then."
```

**Predict.** With tacacs1 stopped, will alice get in? Will the login take longer than usual, and why?

**Task 2.** On `dev1`, end every attempt at the first reject:

```on:dev1
enter candidate
set / system aaa authentication exit-on-reject true
commit now
info flat from running /system aaa authentication
```

Then try the emergency account again from `noc1`, with tacacs1 still up:

```bash on:noc1
try-login emergency Glass-Break-2026-Harbor dev1 "show version"
```

### What happened

`info flat` lists `exit-on-reject true` with the method list and the emergency user. Now the emergency
account, refused by tacacs1, stops there, as the first two steps of the card show. In the lab's capture:

```text
emergency@dev1: Permission denied (publickey,password,keyboard-interactive).
```

and dev1's AAA manager logged the reason:

```text
… dev1 sr_aaa_mgr aaa|…|W: User emergency authentication failed from host 10.60.0.20 in network-instance default
```

The directory's "no" is final. Then the capture stopped tac_plus-ng on tacacs1 by hand
(`pkill -x tac_plus-ng`) and tried the emergency account again, timing the whole `try-login`:

```text
Hostname             : dev1
Chassis Type         : 7220 IXR-D2L
6123 ms
```

With no server answering, dev1 went on to `local`, and the emergency account got in. 6123 ms is one sample
from one run, the SSH login included, not a typical figure: your runs below give your own.

**Explore in the Runs tab.** The Runs tab has one lever, **tacacs1's tac_plus-ng** (up, stopped). Each run
tries two logins to dev1 from noc1, alice and then the emergency account, and prints for each whether it
logged in and after how many milliseconds.

```show
title: "Runs: tacacs1 up, then stopped"
text: "Step through the two runs; fill in the cells from your own runs."
simplifies: "Each run is two SSH logins from noc1. The emergency cells are the capture's; the ? cells are yours to read."
scene:
  type: table
  from: "aaa-office-break-glass capture, Dec 24 (emergency cells); the ? cells from your Runs tab"
tables:
  runs:
    columns: [tacacs1, alice, emergency, emergency's time]
    rows: []
simulate:
  - caption: "tacacs1 up: the capture refused emergency. Pin your own run 1 and read alice's result."
    tables: {runs: {set: [[up, "?", refused, "?"]]}}
  - caption: "The lever stops tac_plus-ng: nothing listens on TCP port 49. The capture let emergency in, once, after 6123 ms."
    tables: {runs: {set: [[stopped, "?", logged in, "6123 ms, one sample"]]}}
    mark: {runs: {stopped: warn}}
  - caption: "Outcome: compare who got in, and how long each attempt took, in the two runs."
```

1. With the lever on **up**, press **Run**, then **Pin** the result.
2. Set the lever to **stopped** and press **Run** again. Compare who got in, and the times.
3. Set the lever back to **up** when you are done: the next task's check needs tacacs1.

Read the times against dev1's server group `timeout 3`: a stopped server may refuse the connection at once,
or never answer. Notice the trade the design makes on purpose: in the outage alice is locked out, and the
person holding the sealed password is not.

```quiz
question: "With exit-on-reject false, what could someone do who knows a local password but is refused by the directory?"
choices:
  - text: "Log in anyway: tacacs1's reject falls through to dev1's local accounts"
    correct: true
    why: "Without exit-on-reject, the next method in the list is tried after a reject too."
  - text: "Nothing: local accounts are tried only when tacacs1 is down"
    why: "That is what exit-on-reject true gives you; it isn't the default."
  - text: "Make tacacs1 accept the local password"
    why: "tacacs1 checks the directory only; it knows nothing about dev1's local accounts."
```

## Part 3 — Every use raises an alert

### The idea

An emergency login is either a real emergency or someone with a stolen password. Either way, people must
know at once. dev1 already logs each attempt in its AAA manager's log. You send those lines to noc1, and
noc1 copies every line that names the emergency account into an alerts file, the thing a monitoring tool
would watch.

```show
title: "An emergency login, logged on noc1"
text: "Step through one attempt with the emergency account and the syslog line it causes."
simplifies: "One syslog message per log line; the message text is trimmed. rsyslog's file writes are one step."
scene:
  type: ladder
  from: "aaa-office-break-glass capture, Dec 24: break-glass-alerts.log on noc1"
  parties: [{noc1: "noc1 (try-login)"}, {dev1: "dev1 (SR Linux)"}, {rsyslog: "noc1 (rsyslog)"}]
simulate:
  - caption: "Someone logs in to dev1 as emergency."
    send: [{from: noc1, to: dev1, label: "SSH: emergency"}]
  - caption: "dev1's AAA manager logs the attempt with facility local6, and sshd logs it too, as for every user."
    mark: {dev1: "logs: User emergency"}
  - caption: "dev1 sends the line to noc1 over UDP port 514."
    send: [{from: dev1, to: rsyslog, label: "syslog local6: User emergency …"}]
  - caption: "rsyslog writes every line to devices.log, and the lines that contain emergency to break-glass-alerts.log too."
    mark: {rsyslog: {text: "alert", tone: bad}}
  - caption: "Outcome: an attempt raises an alert whether it succeeded or not; a refused one may be someone guessing."
```

**Predict.** tacacs1 is up, so an emergency login is refused. Should a refused attempt raise an alert too?

**Task 3.** On `dev1`, send its logs to noc1:

```on:dev1
enter candidate
set / system logging network-instance default
set / system logging remote-server 10.60.0.20 transport udp
set / system logging remote-server 10.60.0.20 remote-port 514
set / system logging remote-server 10.60.0.20 facility local6 priority match-above informational
set / system logging remote-server 10.60.0.20 facility auth priority match-above informational
commit now
```

- `network-instance default`: the network instance SR Linux uses to reach the log servers (Nokia,
  Logging). dev1 reaches noc1 through `ethernet-1/1`, which is in `default`, not through its management
  port.
- `facility … priority match-above informational`: send that facility's lines at informational severity
  and above (more severe).

On `noc1`, receive them and pick out the emergency lines:

```bash on:noc1
cat > /etc/rsyslog.d/50-devices.conf <<'CONF'
module(load="imudp")
input(type="imudp" port="514" ruleset="devices")
ruleset(name="devices") {
	action(type="omfile" file="/var/log/devices.log")
	if ($msg contains "emergency") then {
		action(type="omfile" file="/var/log/break-glass-alerts.log")
	}
}
CONF
systemctl enable rsyslog; systemctl restart rsyslog
try-login emergency Glass-Break-2026-Harbor dev1 "show version"
sleep 3; cat /var/log/break-glass-alerts.log
```

- `module(load="imudp")` and `input(… port="514" ruleset="devices")`: listen on UDP port 514 and send
  every line received there through the ruleset `devices`.
- The first `omfile` action keeps everything; the `if … contains` test copies the emergency lines to the
  alerts file.

### What happened

The alerts file holds every line dev1 logged for the attempt. In the lab's capture, with tacacs1 up:

```text
2026-12-24T11:01:03.841835+00:00 dev1 sshd[9639] Postponed keyboard-interactive for emergency from 10.60.0.20 port 60504 ssh2 [preauth]
2026-12-24T11:01:04.865541+00:00 dev1 sr_aaa_mgr aaa|2546|2897|00004|W: User emergency authentication failed from host 10.60.0.20 in network-instance default
2026-12-24T11:01:04.866169+00:00 dev1 sshd[9639] error: PAM: Authentication failure for emergency from 10.60.0.20
2026-12-24T11:01:04.867333+00:00 dev1 sshd[9639] Failed keyboard-interactive/pam for emergency from 10.60.0.20 port 60504 ssh2
2026-12-24T11:01:04.870496+00:00 dev1 sshd[9639] Connection closed by authenticating user emergency 10.60.0.20 port 60504 [preauth]
```

Two programs on dev1 wrote them: `sr_aaa_mgr`, the AAA manager, and `sshd`, the SSH server, which checks
logins through Pluggable Authentication Modules (PAM). Each line names `emergency`, so the filter copied
each one. `devices.log` holds the same lines among everything else dev1 sends.

A refused attempt is alerted too, which answers the predict question: someone trying the emergency password
on a normal day is worth knowing about.

After a real use, the last rule applies: the password has been typed, maybe read over a shoulder or kept in
a terminal's history, so it is changed and sealed again, and the team writes down who used it and why.

```quiz
question: "Why send the alert to noc1 instead of only logging it on dev1?"
choices:
  - text: "The person logged in as emergency has the netadmin role and could change dev1's own logs"
    correct: true
    why: "A copy on another machine survives what is done on dev1, and noc1 is where people watch."
  - text: "dev1 can't keep a log of logins"
    why: "It does: sr_aaa_mgr logs every session locally."
  - text: "Syslog encrypts the line"
    why: "Plain syslog over UDP is not encrypted; RFC 5425 carries syslog over TLS for that."
```

## Part 4 — After the glass is broken

### The idea

The fourth rule of the design: once the emergency password has been typed, it is no longer a sealed
secret. Someone may have read it over a shoulder, or it sits in a terminal's history. So the end of every
real use is a new password, written down, sealed and stored again, and a note of who used it and why.

This time the outage is the network, not the server: on tacacs1, a `blackhole` route throws away
everything for dev1's address, so tac_plus-ng is running but dev1 can't reach it. That is the case of a
broken link to the server room, and dev1 must wait for its timeout instead of getting a refused
connection.

r1 has the same kind of account, `emergency` with its own password, which `pam_unix` checks only after no
Remote Authentication Dial-In User Service (RADIUS) server answered (`aaa-office-radius-directory`, Part 3). It is rotated the same way after use.

```show
title: "Using the glass, and sealing it again"
text: "Step through the outage, the emergency login and the rotation."
simplifies: "Each login is one message; the alert to noc1 (Part 3) is one mark."
scene:
  type: ladder
  from: "aaa-office-break-glass Task 4 (dev1 SR Linux 25.10, tacacs1 blackhole route)"
  parties: [{noc1: "noc1"}, {dev1: "dev1"}, {tacacs1: "tacacs1"}]
simulate:
  - caption: "tacacs1 drops everything for dev1: the server runs, but dev1 can't reach it."
    mark: {tacacs1: {text: "blackhole", tone: bad}}
  - caption: "The emergency account logs in; dev1 waits for tacacs1, hears nothing, and checks its local password."
    send: [{from: noc1, to: dev1, label: "SSH: emergency"}, {from: dev1, to: tacacs1, label: "authentication", drop: "no answer"}, {from: dev1, to: noc1, label: "logged in"}]
    mark: {noc1: {text: "alert", tone: warn}}
  - caption: "The repair done, the emergency password is changed and sealed again."
    mark: {dev1: "new password"}
  - caption: "Outcome: the password that was typed today no longer opens dev1."
```

**Predict.** After Task 4, someone tries the old emergency password during the outage. Does it work?

**Task 4.** Simulate the outage, use the emergency account, then rotate its password on dev1:

```bash on:tacacs1
ip route add blackhole 10.60.0.30/32
```

```bash on:noc1
try-login emergency Glass-Break-2026-Harbor dev1 "show version"
```

```on:dev1
enter candidate
set / system aaa authentication user emergency password Glass-Break-2027-Harbor
commit now
```

```bash on:noc1
try-login emergency Glass-Break-2026-Harbor dev1 "show version"
try-login emergency Glass-Break-2027-Harbor dev1 "show version"
```

```bash on:tacacs1
ip route del blackhole 10.60.0.30/32
```

- `ip route add blackhole 10.60.0.30/32`: tacacs1 drops every packet for dev1's address, its replies to
  dev1 included (ip-route(8)); `del` removes it.
- The new password replaces the old one in the same `user emergency` entry; the role stays.

### What happened

During the outage, with the old password, the emergency login worked, and noc1's alert log recorded it
(trimmed):

```text
emergency@dev1: 11032 ms: Hostname             : dev1
… dev1 sr_aaa_mgr aaa|…|N: Closed session 122 for user emergency from host 10.60.0.20 in network-instance default
```

About 11 seconds: dev1 waited for tacacs1, which couldn't answer, before it checked its local password.
After the rotation, in the lab's capture:

```text
emergency@dev1: 1191 ms: emergency@dev1: Permission denied (publickey,password,keyboard-interactive).
emergency@dev1: 7071 ms: Hostname             : dev1
```

That answers the prediction: the old password no longer opens dev1, the new one does. With the blackhole
route still in place, two more logins with the new password took 10649 and 15212 ms, and alice, who has
no local account, was refused after 7768 ms. A network outage is slower than a stopped server: a stopped
tac_plus-ng refuses the connection at once, a dropped packet makes dev1 wait for its timeout.

## Summary

- When no AAA server can be reached, nobody from the directory can log in. A break-glass account is one
  local account kept for that day.
- You replaced the factory passwords of both built-in accounts, because anyone who has read the public
  manual knows them.
- A server that says no and a server that doesn't answer are different failures. A no is a decision; silence
  leaves nothing to respect.
- By default dev1 goes on to its local accounts after a reject. You set it to stop at a reject, so the
  emergency account works only when no server answers.
- Every line that names the emergency account is copied to an alerts file on noc1, for refused attempts too.
- Syslog over UDP can lose a line or carry a forged one, so an alert can be missed or false.
- A password that has been typed is no longer sealed. You changed it on dev1 after its use, and the old one
  stopped working.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Account of last resort | NIST's name for a local account used when network resources are unavailable | Accounts of last resort |
| Emergency account (NIST) | an account made for an urgent need and removed or disabled after a set time; not what dev1's break-glass account is | Accounts of last resort |
| Reject | the server's decision that this login is refused | Two kinds of failure |
| Exit on reject | the SR Linux setting that ends a login attempt at the first reject; off by default | Two kinds of failure |
| Syslog | the standard way to send log lines to another machine | Syslog to a central machine |
| Facility | the kind of program a syslog line comes from | Syslog to a central machine |
| Severity | how serious a syslog line is | Syslog to a central machine |
| Factory password | the documented default password of a device's built-in accounts | Part 1 — One local account, and the factory one retired |
| Rotation | giving the account a new password after each real use, then sealing it again | Part 4 — After the glass is broken |

## Verify

```console
labctl check aaa-office-break-glass
```

## Security lens

- **The account is a target.** One password, no directory, the netadmin role. Make it long and random,
  keep it offline, and alert on every attempt, as Task 3 does. `grep emergency /var/log/devices.log` on
  noc1 shows the history.
- **Lost alerts.** Syslog over UDP has no delivery receipt (RFC 5426), and an attacker who can stop the
  alert can hide the login. A TLS transport (RFC 5425), or a second collector, makes
  that harder.
- **The factory password.** It is in public documentation, so leaving it is the same as having no password.
  Rotate it on every new device before it joins the network.
- **Falling through.** `exit-on-reject false` turns every local account into a second way past the
  directory. Check it on every device: `info flat from running /system aaa authentication | grep exit`.

## Further consideration

1. The emergency password works on dev1 only. Harbor has many devices: one emergency password for all of
   them, or one per device? What does each choice cost on the day you must change it?
2. During the outage, accounting records have nowhere to go. How would you rebuild what the emergency user
   did afterward?

## Reference

- [NIST SP 800-53 rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-2, emergency accounts,
  accounts of last resort (Introduction, Concepts)
- [Nokia SR Linux 25.10: Securing access](https://documentation.nokia.com/srlinux/25-10/books/config-basics/secur-access.html):
  the default `admin` and `linuxadmin` users and their factory password, local users and roles, the
  method list moving on when no server responds
- SR Linux 25.10.1 data model on dev1, `/opt/srlinux/models/srl_nokia/models/system/srl_nokia-aaa.yang`:
  `exit-on-reject`, its default `false` and its description
- [Nokia SR Linux 25.10: Logging](https://documentation.nokia.com/srlinux/25-10/books/config-basics/logg.html):
  `remote-server`, the default port 514, the network instance, facilities `auth` and `local6`, the `aaa`
  subsystem
- [RFC 5424: The Syslog protocol](https://www.rfc-editor.org/rfc/rfc5424.html): March 2009; facility and
  severity; §1 a layered design separating message format from transport, obsoletes RFC 3164 (the syslog fold in Concepts)
- [RFC 3164: The BSD syslog protocol](https://www.rfc-editor.org/rfc/rfc3164.html): August 2001; Abstract, the
  observed behavior of syslog, first developed on BSD (the syslog fold in Concepts)
- [RFC 5426: Transmission of syslog messages over UDP](https://www.rfc-editor.org/rfc/rfc5426.html): port 514,
  no acknowledgment; §4.1 lost datagrams not detected or corrected, §5.1 no sender authentication, no
  protection against forgery
- [RFC 5425: TLS transport mapping for syslog](https://www.rfc-editor.org/rfc/rfc5425.html)
- [rsyslog documentation](https://www.rsyslog.com/doc/): `imudp`, rulesets, `omfile`, `contains`
- aaa-office lab files (PYITE, Dec 2026): dev1's AAA configuration and each task's solution; the AAA
  manager's and sshd's log lines from the lab's dispatcher capture (Dec 24)
