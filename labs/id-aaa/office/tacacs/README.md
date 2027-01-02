# TACACS+ for dev1: roles from the directory, every command recorded

## Introduction

**Where the series left off.** In the first two labs of the `aaa-office` series, r1's logins and sw1's
desk ports came to depend on two Remote Authentication Dial-In User Service (RADIUS) servers that read
the office directory. `aaa-primer` tells where Authentication, Authorization and Accounting (AAA) and
its protocols came from; this lab brings in the other one.

**What TACACS+ is for.** The Terminal Access Controller Access-Control System Plus (TACACS+) asks the
same three questions as RADIUS. Its Request for Comments (RFC) says it was first conceived as a general
AAA protocol, and is widely deployed today, but mainly for device administration: authenticating logins
to network devices, authorizing what people do there centrally, and auditing it ([RFC 8907
§1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1)). For that job it can authorize and record
each command on its own, which is what this lab sets up on dev1 (Concepts explains how).

**Where it came from.** TACACS+ is older than its RFC: TACACS began on the Advanced Research Projects Agency Network (ARPANET), TACACS+ was an
Internet-Draft of 1997, and RFC 8907 documented it only in 2020. `aaa-primer`, Introduction, tells that
story.

**Where this lab fits.** This is the third lab of the `aaa-office` series, after
`aaa-office-radius-resilient`, and it builds Part 5 of `aaa-primer`. Next, `aaa-office-break-glass`
asks what dev1 does when tacacs1 can't be reached at all.

## Before you start

- `aaa-primer`, Part 5: why a Terminal Access Controller Access-Control System Plus (TACACS+) server
  reads the directory, priv-lvl to roles, and per-session
  against per-command authorization. This lab builds what that part describes.
- `aaa-office-radius-resilient`: the office as that lab left it, with radius1 and radius2 checking r1's
  and sw1's logins against ldap1 with Remote Authentication Dial-In User Service (RADIUS).
- `id-ldap`: a Lightweight Directory Access Protocol (LDAP) directory of people and groups, and checking a password with a bind.

**Lab credentials** (lab-only test values, never real passwords): alice `Alice-2026` (netadmins), bob
`Bob-2026` (netviewers), carol `Carol-2026` (staff only). tacacs1's own read-only account in the
directory is `cn=tacacs,ou=services,dc=harbor,dc=test`, password `Tacacs-2026`. dev1 and tacacs1 share
the key `dev1-tacacs-secret`.

## Scenario

r1 and the desk ports now ask two RADIUS servers, and those ask the directory. dev1, the office's SR
Linux device, still knows only its own local accounts. Today you give it the same directory through a
TACACS+ server: tacacs1 checks each person's password and groups in ldap1, dev1 turns the answer into a
role, and every command anyone types on dev1 ends up in a log on tacacs1.

| Node | Role today | Address |
|---|---|---|
| `dev1` | SR Linux 25.10, the device people log in to with Secure Shell (SSH) | 10.60.0.30 |
| `tacacs1` | tac_plus-ng, the TACACS+ server; nothing configured yet | 10.60.0.13 |
| `ldap1` | OpenLDAP, the office directory `dc=harbor,dc=test`, inside Transport Layer Security (TLS): LDAP over TLS (LDAPS) | 10.60.0.10 |
| `noc1` | the network team's machine; `try-login USER PASS HOST [CMD\|-]` logs in like a person at a terminal | 10.60.0.20 |
| `r1` | the router between the server room and the desks | 10.60.0.1 |

## Concepts for this lab

### TACACS+ in one page

TACACS+ is a protocol for device logins (Request for Comments (RFC) 8907). It answers the same three questions as RADIUS, Authentication, Authorization and Accounting (AAA),
but as three separate exchanges, each with its own messages:

| Exchange | The device asks | tacacs1 answers |
|---|---|---|
| authentication (RFC 8907 §5) | "is this bob, with this password?" | pass or fail |
| authorization (§6) | "bob wants a shell: what may he have?" | pass, with values such as `priv-lvl`, or fail |
| accounting (§7) | "bob started, then finished, `show version`" | a receipt |

It runs over the Transmission Control Protocol (TCP), server port 49 (RFC 8907 §3.4). The device and the
server share a key, and the body of every packet is scrambled with a pad made from that key with Message
Digest 5 (MD5), which the RFC calls obfuscation, not encryption (§4.5, §10.1).

The RFC itself says this gives "no meaningful integrity, privacy, or replay protection" (§10.1), and that
TACACS+ must run over a network that is separated from other traffic and protects it (§10.5). RFC 9887
(December 2025) carries TACACS+ inside TLS 1.3 on TCP port 300 instead. This lab uses the classic port 49 on
the server-room network.

Why three exchanges instead of one? RFC 8907 calls the separation "a key element of the design": it
"makes TACACS+ a suite of three protocols", a deployment need not use all three, and the separation is
useful for device administration, where each command in a session can be authorized and recorded on its
own. TCP was chosen "to ensure reliable delivery" ([RFC 8907 §1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1)).
One consequence: the protocol makes no provision to link an authorization request to the
authentication before it (§1).

**priv-lvl** is a number from 0 to 15 (RFC 8907 §9): 1 is a normal logged-in session, 15 the highest. What
a level allows is up to the device.

### tac_plus-ng and its directory back end

tac_plus-ng is Marc Huber's TACACS+ server (event-driven-servers on GitHub). Its configuration has a few
parts you will write:

- **`device`**: who may ask, by address, and the key it uses.
- **a MAVIS module**: MAVIS (Modular Attribute-Value Interchange System) is how tac_plus-ng asks an outside
  program about users. `ldapmavis-mt` is the one for LDAP. It searches for the person as tacacs1's own
  account, checks the password with a bind as the person, then searches the groups the person is a
  `member` of (`groupOfNames`), and hands them back as `memberof` (tac_plus-ng manual, LDAP back-ends).
- **`profile`**: what to answer. A small `script` decides, for example "for a shell, set priv-lvl 15".
- **`ruleset`**: which profile a person gets, by testing `memberof` against a pattern.

### SR Linux's side

dev1 needs four things (Nokia SR Linux 25.10, Securing access):

| Setting | Does |
|---|---|
| `server-group tac type tacacs` | the TACACS+ servers to ask, with the key and a timeout |
| `authentication-method [ tac local ]` | the order: tacacs1 first, dev1's own accounts next |
| `priv-lvl-authorization true` | take the priv-lvl from the authorization answer and pick roles with it |
| `authorization role <name> tacacs priv-lvl N` | the level a role belongs to |

A person gets every role whose level is equal to or lower than the level the server returned (Nokia, Securing
access). The role's rules, under `system configuration role`, say what it may read or write, and
its `services` list says how the person may come in: `cli` is the command-line interface (CLI).

## Part 1 — tac_plus-ng reads the directory

### The idea

tacacs1 keeps no users of its own. For each login it asks ldap1 two questions: is the password right, and
which groups is this person in? The groups pick a profile, and the profile picks the level. carol, who is
in neither network group, gets no profile, so she is refused.

```show
title: "What tacacs1 asks ldap1 for one login"
text: "Step through ldapmavis-mt checking alice's password and groups, and the ruleset picking her profile."
simplifies: "The TLS handshake and the LDAP search filters are left out. Each step is one LDAP exchange."
scene:
  type: ladder
  from: "aaa-office-tacacs Task 1 config, tac_plus-ng 5c1a5bcd; its manual, LDAP back-ends"
  parties: [{dev1: "dev1 (SR Linux)"}, {tacacs1: "tacacs1"}, {ldap1: "ldap1 (OpenLDAP)"}]
simulate:
  - caption: "alice logs in to dev1 over SSH. dev1 sends her name and password to tacacs1 on TCP port 49."
    send: [{from: dev1, to: tacacs1, label: "authentication: alice"}]
  - caption: "ldapmavis-mt binds as cn=tacacs, tacacs1's read-only account, and finds alice's entry under ou=people."
    send: [{from: tacacs1, to: ldap1, label: "search uid=alice (as cn=tacacs)"}, {from: ldap1, to: tacacs1, label: "uid=alice,ou=people,…"}]
  - caption: "It binds as alice with the password she typed. Only ldap1 checks it: tacacs1 never sees the stored password."
    send: [{from: tacacs1, to: ldap1, label: "bind as alice"}, {from: ldap1, to: tacacs1, label: "bind ok"}]
  - caption: "It searches ou=groups for groups with member=alice and gets back cn=netadmins,ou=groups,dc=harbor,dc=test."
    send: [{from: tacacs1, to: ldap1, label: "groups with member=alice"}, {from: ldap1, to: tacacs1, label: "cn=netadmins,…"}]
    mark: {tacacs1: "memberof: netadmins"}
  - caption: "The ruleset tests memberof against /^cn=netadmins,/ and picks the netadmin profile. Authentication passes."
    send: [{from: tacacs1, to: dev1, label: "pass"}]
    mark: {tacacs1: "profile netadmin"}
  - caption: "Outcome: the directory decides. Remove alice from netadmins in ldap1, and her next login gets no profile."
```

**Predict.** carol's password is right, and she is in `staff`. Which step of the card does she get
through, and where does her login stop?

**Task 1.** On `tacacs1`, write tac_plus-ng's configuration, check it, and start the server:

```bash on:tacacs1
cat > /etc/tac_plus-ng/tac_plus-ng.cfg <<'CFG'
#!/usr/local/sbin/tac_plus-ng
id = spawnd {
	listen = { port = 49 }
	spawn = { instances min = 1 instances max = 4 }
	background = yes
}
id = tac_plus-ng {
	log access { destination = /var/log/tac_plus-ng/access.log }
	log authz { destination = /var/log/tac_plus-ng/authz.log }
	log acct { destination = /var/log/tac_plus-ng/acct.log }
	access log = access
	authorization log = authz
	accounting log = acct
	mavis module = external-mt {
		setenv LDAP_HOSTS = "ldaps://ldap1"
		setenv LDAP_BASE = "ou=people,dc=harbor,dc=test"
		setenv LDAP_BASE_GROUP = "ou=groups,dc=harbor,dc=test"
		setenv LDAP_USER = "cn=tacacs,ou=services,dc=harbor,dc=test"
		setenv LDAP_PASSWD = "Tacacs-2026"
		setenv LDAP_OPT_X_TLS_CACERTFILE = "/etc/tac_plus-ng/harbor-ca.crt"
		exec = /usr/local/sbin/ldapmavis-mt
	}
	login backend = mavis
	user backend = mavis
	pap backend = mavis
	device dev1 {
		address = 10.60.0.30
		key = "dev1-tacacs-secret"
	}
	profile netadmin {
		script {
			if (service == shell) {
				if (cmd == "") set priv-lvl = 15
				permit
			}
		}
	}
	profile netviewer {
		script {
			if (service == shell) {
				if (cmd == "") set priv-lvl = 1
				permit
			}
		}
	}
	ruleset {
		rule {
			script {
				if (memberof =~ /^cn=netadmins,/) { profile = netadmin permit }
				if (memberof =~ /^cn=netviewers,/) { profile = netviewer permit }
			}
		}
	}
}
CFG
chmod 640 /etc/tac_plus-ng/tac_plus-ng.cfg
/usr/local/sbin/tac_plus-ng -P /etc/tac_plus-ng/tac_plus-ng.cfg && echo config ok
/usr/local/sbin/tac_plus-ng /etc/tac_plus-ng/tac_plus-ng.cfg
ss -ltnp | grep ':49 '
```

- `spawnd` is the part that listens on port 49 and hands each connection to a tac_plus-ng process.
- The three `log` blocks name the files; `access`, `authorization` and `accounting log` say which goes
  where.
- The `setenv` lines configure `ldapmavis-mt`: the server, where people and groups live, tacacs1's own
  account, and the certificate authority (CA) file that ldap1's certificate must chain to. `ldaps://`
  means LDAPS.
- `login`, `user` and `pap backend = mavis`: passwords and users come from the MAVIS module, not from
  the file.
- `if (cmd == "")`: a shell's start has no command in it. The manual's own example permits that case
  "required for shell startup"; here it also sets the level.
- `chmod 640`: the file holds the directory password and the device key.
- `tac_plus-ng -P` only parses the file and reports errors; the next line starts the server.

### What happened

```text
LISTEN 0      128                *:49               *:*    users:(("tac_plus-ng",pid=314,fd=5))
```

tacacs1 now listens on TCP port 49. Nobody asks it yet: dev1 still checks only its own accounts. In the
predict question, carol gets through every step but the last. Her bind works and ldap1 returns `staff`,
but no rule in the ruleset matches `cn=staff,…`, so she gets no profile. tac_plus-ng refuses a login no
rule permits. You will read that in its access log in Part 2.

```quiz
question: "ldapmavis-mt binds as alice with the password she typed. Why not read her password from ldap1 instead?"
choices:
  - text: "ldap1 lets nobody read userPassword; a bind as the person is how the directory checks a password"
    correct: true
    why: "ldap1's access rule for userPassword is 'by anonymous auth by * none': it may be used for a bind, never read."
  - text: "Reading it would be slower than a bind"
    why: "Speed isn't the point; the service account isn't allowed to read the password at all."
  - text: "TACACS+ can't carry a password"
    why: "dev1 sends the password to tacacs1 in the authentication exchange; the question is how tacacs1 checks it."
```

## Part 2 — A role on dev1 from priv-lvl

### The idea

dev1 now has to ask tacacs1, then turn the answer into a role. SR Linux makes one decision per session:
after the password, it sends an authorization request for the shell, and the `priv-lvl` in the reply picks
the roles for the whole session. It does not ask tacacs1 about each command; the role's rules decide
those on dev1 itself.

```show
title: "bob on dev1: a level, a role, and a refused change"
text: "Step through bob's login, the authorization reply, and the set command his role refuses."
simplifies: "Each exchange is drawn as one message each way; the log lines are trimmed from the lab's capture."
scene:
  type: ladder
  from: "aaa-office-tacacs capture, Dec 24: tac_plus-ng 5c1a5bcd on tacacs1, SR Linux 25.10.1 on dev1"
  parties: [{noc1: "noc1 (bob)"}, {dev1: "dev1 (SR Linux)"}, {tacacs1: "tacacs1"}]
simulate:
  - caption: "bob logs in from noc1. dev1 asks tacacs1, which checks him in ldap1. access.log: shell login succeeded."
    send: [{from: noc1, to: dev1, label: "SSH: bob, password"}, {from: dev1, to: tacacs1, label: "authentication: bob"}, {from: tacacs1, to: dev1, label: "pass"}]
  - caption: "dev1 asks for bob's shell. bob is in netviewers, so the profile is netviewer. authz.log: netviewer permit shell."
    send: [{from: dev1, to: tacacs1, label: "authorization: shell, bob"}, {from: tacacs1, to: dev1, label: "pass, priv-lvl=1"}]
    mark: {dev1: "bob: netviewer"}
  - caption: "bob tries to change dev1's configuration. dev1 checks his role's rules itself and asks tacacs1 nothing."
    send: [{from: noc1, to: dev1, label: "set / … description …", drop: "No authorization"}]
  - caption: "Outcome: one decision for the session, made from a directory group. The role on dev1 refuses each change."
```

**Predict.** dev1's method list is `[ tac local ]`. carol has no account on dev1. What does she see when
tacacs1 refuses her?

**Task 2.** On `dev1`, point logins at tacacs1 and give the two levels their roles:

```on:dev1
enter candidate
set / system aaa server-group tac type tacacs
set / system aaa server-group tac timeout 3
set / system aaa server-group tac priv-lvl-authorization true
set / system aaa server-group tac server 10.60.0.13 network-instance default
set / system aaa server-group tac server 10.60.0.13 tacacs secret-key dev1-tacacs-secret
set / system aaa authentication authentication-method [ tac local ]
set / system aaa authorization role netadmin tacacs priv-lvl 15
set / system aaa authorization role netviewer tacacs priv-lvl 1
set / system configuration role netadmin rule / action write
set / system configuration role netviewer rule / action read
set / system aaa authorization role netadmin services [ cli ]
set / system aaa authorization role netviewer services [ cli ]
commit now
```

- `timeout 3`: how long dev1 waits for tacacs1 before it tries the next server or method.
- `network-instance default`: every RADIUS or TACACS+ server "must be assigned to a network instance"
  (Nokia, Securing access), the one dev1 reaches it through. Nokia's examples use `mgmt`, the management
  port; dev1 reaches tacacs1 through `ethernet-1/1`, which is in `default`.
- `rule / action write` lets netadmin change anything; `action read` lets netviewer only look.
- `services [ cli ]`: a role grants no service until you list one. A session whose service no role grants
  is closed (Nokia, Securing access).

Then, on `noc1`, try the three people:

```bash on:noc1
printf 'enter candidate\nset / interface ethernet-1/1 description "server room (sw2)"\ncommit now\n' | try-login alice Alice-2026 dev1 -
try-login bob Bob-2026 dev1 "show version"
printf 'enter candidate\nset / interface ethernet-1/1 description "bob was here"\ncommit now\n' | try-login bob Bob-2026 dev1 -
try-login carol Carol-2026 dev1 "show version"
```

- `try-login USER PASS HOST CMD` logs in once with SSH and runs `CMD`; `-` reads the commands from
  standard input, one per line, as if typed at dev1's prompt.

### What happened

alice's commit ends with `All changes have been committed. Leaving candidate mode.` bob may look:

```text
Hostname             : dev1
Chassis Type         : 7220 IXR-D2L
…
OS                   : SR Linux
Software Version     : v25.10.1
…
```

His change is refused by his role. In the lab's capture, his change to the port description gave:

```text
At line 2: Error: No authorization to execute command: 'set / interface ethernet-1/1 description test'
```

`At line 2` is the `set` line: line 1, `enter candidate`, raised no error. The refusal comes when he tries
to change something. On `dev1`, the configuration you committed reads like this (the SSH keys,
password hashes and the encrypted key are cut):

```text
    authentication {
        authentication-method [
            tac
            local
        ]
        …
    }
    authorization {
        role netadmin {
            services [
                cli
            ]
            tacacs {
                priv-lvl 15
            }
        }
        role netviewer {
            …
                priv-lvl 1
        …
    server-group tac {
        type tacacs
        timeout 3
        priv-lvl-authorization true
        server 10.60.0.13 {
            network-instance default
            tacacs {
                secret-key $aes1$…
            }
        }
    }
```

SR Linux stores the key encrypted (`$aes1$…`), not as you typed it.

carol gets `carol@dev1: Permission denied (publickey,password,keyboard-interactive).` On `tacacs1`, read
the two logs:

```bash on:tacacs1
tail -n 4 /var/log/tac_plus-ng/access.log /var/log/tac_plus-ng/authz.log
```

```text
==> /var/log/tac_plus-ng/access.log <==
2026-12-24 10:56:46 +0000 10.60.0.30	bob	ssh	10.60.0.20	shell login succeeded
2026-12-24 10:56:57 +0000 10.60.0.30	carol	ssh	10.60.0.20	shell login denied by ACL
…
==> /var/log/tac_plus-ng/authz.log <==
2026-12-24 10:56:41 +0000 10.60.0.30	alice	ssh	10.60.0.20	netadmin	permit	shell
2026-12-24 10:56:46 +0000 10.60.0.30	bob	ssh	10.60.0.20	netviewer	permit	shell
```

Each line has the time, the device (`10.60.0.30`, dev1), the person, how they came in (`ssh`), from where
(`10.60.0.20`, noc1), then the result. The authorization lines name the profile. carol's line says "denied
by ACL" (access control list): the ruleset matched nothing for her. With tacacs1's "no", dev1 has nothing
to log her in with: she has no local account. carol tried twice, because `try-login` allows one password
prompt and SSH offers two methods (`password`, `keyboard-interactive`). On dev1 itself, SR Linux's AAA
manager logs each session (from the T9 hand trial):

```text
… sr_aaa_mgr: aaa|…|N: Opened session 26 for user alice from host 10.60.0.20 in network-instance default
… sr_aaa_mgr: aaa|…|N: User alice on session 26 successfully authenticated from host 10.60.0.20 in network-instance default
```

alice has level 15, so she holds both roles: each role at or below the level returned applies.

**Explore in the Runs tab.** The Runs tab has one lever, **bob's network group (ldap1)** (netviewers,
netadmins). Each run logs bob in to dev1 from noc1 and tries one change to the port description, then
puts the description back as alice.

```show
title: "Runs: bob's group in the directory, and what dev1 lets him do"
text: "Step through the two runs; fill in the second one from your own run."
simplifies: "Each run is one login and one configuration change; the ? cells are for you to read from your run."
scene:
  type: table
  from: "aaa-office-tacacs Runs tab; first row from the lab's capture (Dec 24), second from your run"
tables:
  runs:
    columns: [bob's group, priv-lvl, role on dev1, his change]
    rows: []
simulate:
  - caption: "Run 1, pinned: bob in netviewers. tacacs1's ruleset gives the netviewer profile, priv-lvl 1, and dev1 refuses the change."
    tables: {runs: {set: [[netviewers, "1", netviewer, refused]]}}
    mark: {runs: {netviewers: ok}}
  - caption: "The lever moves bob to netadmins in ldap1. Nothing changes on tacacs1 or dev1. Run again and read the result."
    tables: {runs: {set: [[netadmins, "?", "?", "?"]]}}
    mark: {runs: {netadmins: warn}}
  - caption: "Outcome: compare the two pinned runs. Only the directory changed between them."
```

1. With the lever on **netviewers**, press **Run**, then **Pin** the result.
2. Set the lever to **netadmins** and press **Run** again. Compare the two.
3. Set the lever back to **netviewers** when you are done.

The second run's level comes from the ruleset you wrote, and the role from the levels you set on dev1. The
point: an access change is made in one place, the directory, and the next login picks it up.

```quiz
question: "bob is moved to netadmins while he is logged in to dev1. When can he commit a change?"
choices:
  - text: "After he logs in again: dev1 picks his roles once per session"
    correct: true
    why: "The level comes in the authorization reply for the shell at login; SR Linux keeps those roles for the session."
  - text: "At once: dev1 asks tacacs1 before every command"
    why: "That would be per-command authorization (RFC 8907 §8.2, a request with cmd and cmd-arg for each command); dev1 checks commands against its own roles."
  - text: "Only after someone adds bob to the netadmin role on dev1"
    why: "dev1's roles hold no people; the level from tacacs1 picks the role."
```

## Part 3 — Every command on record

### The idea

A role decides what someone may do. It doesn't say what they did. For that, the device sends an accounting
record for every command: one when it starts, one when it stops (RFC 8907 §7.2 for the start and stop flags;
§8.3 says a client configured for command accounting "MUST" send a start for every command entered; SR
Linux: `record start-stop`). The records land on tacacs1, away from the device, so a person who changes dev1
can't erase the trace on dev1 alone.

**Predict.** bob's change in Task 2 was refused. Will tacacs1 have a record of the `set` he typed?

```show
title: "What tacacs1's accounting log holds"
text: "Step through the records dev1 sent for bob's logins."
simplifies: "Lines of acct.log from the lab's capture, times and fields as logged."
scene:
  type: terminal
  host: "root@tacacs1"
  prompt: "#"
  from: "aaa-office-tacacs capture, Dec 24, tac_plus-ng 5c1a5bcd, SR Linux 25.10.1"
simulate:
  - caption: "bob ran show version over SSH: a start record when the command began, a stop when it ended."
    run:
      cmd: grep -P '\tbob\t' /var/log/tac_plus-ng/acct.log
      out: |
        …
        2026-12-24 10:57:34 +0000 10.60.0.30	bob	ssh	10.60.0.20	start	shell	show version
        2026-12-24 10:57:35 +0000 10.60.0.30	bob	ssh	10.60.0.20	stop	shell	show version
      hl: {"show version": ok}
  - caption: "His next session began with enter candidate: recorded the same way, start and stop, as the full string he typed."
    run:
      cmd: ""
      out: |
        2026-12-24 10:58:08 +0000 10.60.0.30	bob	ssh	10.60.0.20	start	shell	enter candidate
        2026-12-24 10:58:08 +0000 10.60.0.30	bob	ssh	10.60.0.20	stop	shell	enter candidate
      hl: {"enter candidate": warn}
  - caption: "Outcome: who, on which device, from where, what, and when it started and stopped."
```

**Task 3.** On `dev1`, send a record for every command to tacacs1:

```on:dev1
enter candidate
set / system aaa accounting accounting-method [ tac ]
set / system aaa accounting event command record start-stop
commit now
```

- `accounting-method [ tac ]`: send accounting to the `tac` server group.
- `event command record start-stop`: a record when each command starts and when it stops (Nokia,
  Securing access).

Then, on `noc1`, log in as bob and type a command, and read the log on `tacacs1`:

```bash on:noc1
try-login bob Bob-2026 dev1 "show version"
```

```bash on:tacacs1
grep -P '\tbob\t' /var/log/tac_plus-ng/acct.log | tail -n 4
```

### What happened

You'll see a `start` and a `stop` record of `show version` from `10.60.0.30` as bob, in the same form as
on the card. The command is the full CLI string as typed: an investigator reads what was typed, not a
summary. And the predict question: in the lab's capture, bob's refused changes were recorded too, start and
stop, a few lines further up:

```text
2026-12-24 10:56:56 +0000 10.60.0.30	bob	ssh	10.60.0.20	start	shell	set / interface ethernet-1/1 description "bob was here"
2026-12-24 10:56:56 +0000 10.60.0.30	bob	ssh	10.60.0.20	stop	shell	set / interface ethernet-1/1 description "bob was here"
…
2026-12-24 10:58:08 +0000 10.60.0.30	bob	ssh	10.60.0.20	start	shell	set / interface ethernet-1/1 description test
2026-12-24 10:58:08 +0000 10.60.0.30	bob	ssh	10.60.0.20	stop	shell	set / interface ethernet-1/1 description test
```

That is what this lab shows: dev1 records every command line it is given, also one its role then refuses.
The stop record alone doesn't say the command failed; dev1's own reply to bob did. A refused change is
still worth reading: someone tried it.

A record is only as good as its delivery. dev1 sends it over the same TCP port 49 to the same server. If
tacacs1 is down, there is nobody to receive the records, and `aaa-office-break-glass` deals with that day.

```quiz
question: "Why does Harbor keep command records on tacacs1 rather than only in dev1's own log?"
choices:
  - text: "Someone with full rights on dev1 can change dev1's logs, but not tacacs1's"
    correct: true
    why: "A record held elsewhere survives a change made on the device itself."
  - text: "dev1 can't log commands"
    why: "It can; sr_aaa_mgr logs sessions locally too. The point is where the copy lives."
  - text: "TACACS+ accounting decides which commands are allowed"
    why: "Accounting records; the role on dev1 decides."
```

## Part 4 — Asking about each command

### The idea

dev1 asks tacacs1 once per login: "bob wants a shell". The answer, priv-lvl 1, picks a role, and from
then on dev1's role decides every command by itself. TACACS+ also has a second model. The device asks
before **each** command: the authorization request then carries the command as `cmd` and each word after
it as a `cmd-arg`, and the server answers pass or fail for that one line (RFC 8907 §8.2, which calls the
two models session-based and command-based). Many routers and switches work this way. SR Linux's guide
describes no such per-command request to a TACACS+ server, so dev1 can't show it.

noc1 can. It has a small client, `tacacs-probe`, that sends exactly the request such a device would send
before one command:

```text
tacacs-probe SERVER KEY USER COMMAND [WORDS...]
```

It sends an authorization request with `service=shell`, `cmd=` the first word, a `cmd-arg=` for each
further word and the closing `cmd-arg=<cr>` that marks the end of the line, as RFC 8907 §8.2 describes,
and prints the server's status: `PASS_ADD` (allowed) or `FAIL` (refused).

The server side is a profile script that tests `cmd`. tac_plus-ng gives the script the whole command line
in `cmd`; for the login itself it is empty, which is how the profiles in Task 1 tell a shell request from
a command.

```show
title: "bob types two commands on a device that asks per command"
text: "Step through the two requests noc1 sends for bob, and tacacs1's answers."
simplifies: "Each request is one message each way over one TCP connection; the login before them is left out."
scene:
  type: ladder
  from: "aaa-office-tacacs capture, Dec 25: tacacs-probe on noc1, tac_plus-ng 5c1a5bcd authz.log"
  parties: [{noc1: "noc1 (tacacs-probe)"}, {tacacs1: "tacacs1"}]
simulate:
  - caption: "Before the command runs, the device asks: may bob run show version?"
    send: [{from: noc1, to: tacacs1, label: "AUTHOR bob: show version <cr>"}]
  - caption: "bob's directory groups put him in the netviewer profile, and its script tests the line: it starts with show."
    mark: {tacacs1: "cmd =~ /^show /"}
  - caption: "PASS_ADD: the device runs the command."
    send: [{from: tacacs1, to: noc1, label: "PASS_ADD", color: "#2b8a3e"}]
  - caption: "Next line: configure terminal. Not a show command, so the script reaches deny."
    send: [{from: noc1, to: tacacs1, label: "AUTHOR bob: configure terminal"}, {from: tacacs1, to: noc1, label: "FAIL", color: "#c92a2a"}]
    mark: {noc1: {text: "refused", tone: bad}}
  - caption: "Outcome: the server, not the device, said no to this one line, and wrote it in its log."
```

**Predict.** Before Task 4, tacacs1 has no `device` entry for noc1. What does `tacacs-probe` get back
when it asks from noc1?

**Task 4.** On `tacacs1`, let noc1 ask with its own key, and give the netviewer profile a rule per
command: show commands yes, anything else no:

```bash on:tacacs1
c=/etc/tac_plus-ng/tac_plus-ng.cfg
grep -q 'device noc1' $c || python3 -c '
p="/etc/tac_plus-ng/tac_plus-ng.cfg"; s=open(p).read()
s=s.replace("\tdevice dev1 {", "\tdevice noc1 {\n\t\taddress = 10.60.0.20\n\t\tkey = \"noc1-tacacs-secret\"\n\t}\n\tdevice dev1 {", 1)
s=s.replace("\t\t\t\tif (cmd == \"\") set priv-lvl = 1\n\t\t\t\tpermit\n", "\t\t\t\tif (cmd == \"\") {\n\t\t\t\t\tset priv-lvl = 1\n\t\t\t\t\tpermit\n\t\t\t\t}\n\t\t\t\tif (cmd =~ /^show /) permit\n\t\t\t\tdeny\n", 1)
open(p, "w").write(s)'
sed -n '/device noc1/,/ruleset/p' $c
/usr/local/sbin/tac_plus-ng -P $c && { pkill -x tac_plus-ng; for i in $(seq 50); do pgrep -x tac_plus-ng >/dev/null || break; sleep 0.2; done; /usr/local/sbin/tac_plus-ng $c; }
```

- The first `replace` adds a `device` block for noc1 (10.60.0.20) with its own key, in front of dev1's.
  Each device gets its own key, so one leaked key opens one device's conversation, not all of them.
- The second rewrites the netviewer profile. For the login (`cmd == ""`) it still sets priv-lvl 1 and
  permits; for a command, `=~ /^show /` permits a line that starts with `show `, and `deny` refuses
  everything else. The netadmin profile stays as it was: it permits every line.
- `grep -q 'device noc1' $c ||` skips the edit when it is already done, so the block can run twice.
- `tac_plus-ng -P` checks the file before the restart, as in Task 1.

Then ask, from noc1, as bob, alice and carol:

```bash on:noc1
tacacs-probe 10.60.0.13 noc1-tacacs-secret bob show version
tacacs-probe 10.60.0.13 noc1-tacacs-secret bob configure terminal
tacacs-probe 10.60.0.13 noc1-tacacs-secret alice configure terminal
tacacs-probe 10.60.0.13 noc1-tacacs-secret carol show version
```

```bash on:tacacs1
tail -n 4 /var/log/tac_plus-ng/authz.log
```

### What happened

noc1's four answers:

```text
bob 'show version': PASS_ADD
bob 'configure terminal': FAIL
alice 'configure terminal': PASS_ADD
carol 'show version': FAIL
```

And tacacs1's authorization log, one line per question: the device (10.60.0.20, noc1), the user, the
port, the address, the profile, the answer, the service and the command line as asked:

```text
2026-12-25 22:05:57 +0000 10.60.0.20	bob	tty1	10.60.0.20	netviewer	permit	shell	show version <cr>
2026-12-25 22:05:57 +0000 10.60.0.20	bob	tty1	10.60.0.20	netviewer	deny	shell	configure terminal <cr>
2026-12-25 22:05:57 +0000 10.60.0.20	alice	tty1	10.60.0.20	netadmin	permit	shell	configure terminal <cr>
2026-12-25 22:05:57 +0000 10.60.0.20	carol	tty1	10.60.0.20		deny	shell	show version <cr>
```

carol's line has no profile: no rule in the ruleset matched her groups, so the answer is the default,
deny. Compare the lines above them in the same log, from dev1 (10.60.0.30), one per login:

```text
2026-12-25 22:04:44 +0000 10.60.0.30	alice	ssh	10.60.0.20	netadmin	permit	shell	
2026-12-25 22:04:48 +0000 10.60.0.30	bob	ssh	10.60.0.20	netviewer	permit	shell	
```

The last field is empty: dev1 asked for a shell, not for a command. For the prediction: in the lab's
capture before Task 4, tac_plus-ng reset noc1's connection without a reply (Python's `Connection reset by
peer`; `tacacs-probe` now reports that as `connection closed with no reply`). A device the server doesn't
know gets nothing, not even a FAIL. And with the wrong key, the reply can't be read:
`the reply does not decode with this key`.

The cost of this model is one more round trip to tacacs1 before every line someone types, and a device
that can't reach any server has nobody to ask. `aaa-office-break-glass` looks at that day for dev1.

```quiz
question: "On a device that asks per command, tacacs1 answers FAIL to bob's configure terminal. Who decided?"
choices:
  - text: "tacacs1's netviewer profile, for that one command line"
    correct: true
    why: "In command-based authorization the server answers each line (RFC 8907 §8.2); the device only carries out the answer."
  - text: "The device's role for priv-lvl 1"
    why: "That is the session-based model dev1 uses. Here the device asked about the line itself."
  - text: "ldap1, because bob is not in netadmins"
    why: "ldap1 only says which groups bob is in; the profile script turns that into permit or deny."
```

## Summary

- TACACS+ answers who you are, what you may do and what you did in three separate exchanges, over TCP port
  49.
- tacacs1 keeps no users. For each login it checks the password in ldap1 with a bind, reads the person's
  groups, and lets the groups pick a profile.
- A person no rule matches gets nothing. carol's password was right, and she was still refused.
- dev1 takes one decision per session: the privilege level in the authorization reply picks the person's
  roles, and dev1's own rules then decide each command.
- dev1 sends tacacs1 a record when a command starts and when it stops, also for a command the role refuses.
  The stop alone doesn't say that the command failed.
- Other devices ask before each command. You wrote a rule that lets bob's show commands through and refuses
  the rest, and tested it with a scripted client.
- The shared key gives no real privacy or integrity, so TACACS+ belongs on a separated network or inside TLS
  1.3.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Authorization exchange | the device asks what a person may have; the answer can carry values such as a privilege level | TACACS+ in one page |
| Obfuscation | the scrambling of a packet's body with a pad made from the shared key; weaker than encryption | TACACS+ in one page |
| Privilege level (priv-lvl) | a number from 0 to 15; what a level allows is up to the device | TACACS+ in one page |
| MAVIS | how tac_plus-ng asks an outside program, here the LDAP one, about users | tac_plus-ng and its directory back end |
| Profile | the part of tac_plus-ng's configuration that says what to answer | tac_plus-ng and its directory back end |
| Ruleset | the rules that pick a person's profile from their groups | tac_plus-ng and its directory back end |
| Role | a named set of rules on dev1 that says what a person may read or write | SR Linux's side |
| Command accounting | a record for every command, one at its start and one at its stop | Part 3 — Every command on record |
| Per-session authorization | one question at login; the device then decides every command by itself | Part 4 — Asking about each command |
| Per-command authorization | the device asks the server before each command | Part 4 — Asking about each command |

## Verify

```console
labctl check aaa-office-tacacs
```

## Implementation notes

<details class="deeper"><summary>Going deeper: what the trial showed about roles and services</summary>

In the trial, before the roles listed `services [ cli ]`, tacacs1's authorization log showed `netadmin
permit shell` for alice, yet dev1 refused her: `sr_aaa_mgr` logged `User alice authentication failed from
host 10.60.0.20`. Nokia's guide says a role grants no service by default, and a session whose service no
role grants is closed. Once both roles listed `cli`, the same login worked. So a "permit" in the server's
log is not proof the device let the person in: read both sides.

SR Linux's guide describes per-command checks for RADIUS-supplied rules, not a per-command TACACS+
authorization request. dev1 sends one authorization request per session; Part 4 shows the per-command
model with a scripted client on noc1 instead of a device.

</details>

## Security lens

- **The key is weak protection.** TACACS+ obfuscation gives no real privacy or integrity (RFC 8907 §10.1).
  Keep port 49 on a separated management network (§10.5), or move to TACACS+ over TLS 1.3 (RFC 9887) where
  both ends support it. Watch who talks to tacacs1: `ss -tn 'sport = :49'` on tacacs1.
- **Default deny.** carol got nothing because no rule matched. A rule such as "permit anyone who
  authenticates" would give every directory user a shell. Read the ruleset after each change; `tac_plus-ng
  -P` checks syntax, not intent.
- **The service account.** `cn=tacacs` reads the directory, and its password sits in tac_plus-ng.cfg. Keep
  the file at mode 640 and the account read-only.
- **Watch the records.** `shell login denied by ACL` in access.log means the password was right and no
  rule gave the person a profile, as for carol: a person in the wrong groups, or a ruleset that misses
  them. A wrong password leaves a different line; in the lab's capture, bob with a wrong password from noc1
  left `10.60.0.30 bob ssh 10.60.0.20 shell login failed`. Many of those for one name, or for many names
  from one address, look like someone guessing. A `commit now` from an unexpected user in acct.log is worth a question
  too.

## Further consideration

1. Part 4's profile allows any line that starts with `show `. Which show commands might a viewer still
   not be meant to see, and how would you write the rule for them?
2. Accounting records go to the same single tacacs1. Where would a second copy live, and how would you
   notice a gap in the records?

## Reference

- [RFC 8907: The TACACS+ protocol](https://www.rfc-editor.org/rfc/rfc8907.html): §3.4 TCP port 49, §4.5 data
  obfuscation, §1 the separation of the three exchanges, TCP for reliable delivery, no link between
  authentication and authorization, widely deployed today for device
  administration (Introduction), §5
  authentication, §6 authorization, §7 accounting start and stop, §8.2 the cmd and cmd-arg
  arguments for command or session authorization, §8.3 command accounting, §9 privilege levels, §10.1 and
  §10.5 security of the protocol and best practices
- [RFC 9887: TACACS+ over TLS 1.3](https://www.rfc-editor.org/rfc/rfc9887.html): December 2025, TCP port 300
- [event-driven-servers (tac_plus-ng)](https://github.com/MarcJHuber/event-driven-servers): the server,
  `spawnd`, and the `ldapmavis-mt` back end
- [tac_plus-ng manual](https://github.com/MarcJHuber/event-driven-servers/blob/master/tac_plus-ng/doc/manual.xml):
  `device`, `profile` scripts and `cmd == ""` for shell startup, `ruleset`, `memberof`, the LDAP back-ends'
  group searches after the password check, "Denied by ACL"
- [Nokia SR Linux 25.10: Securing access](https://documentation.nokia.com/srlinux/25-10/books/config-basics/secur-access.html):
  server groups and their timeout, the authentication method list, `priv-lvl-authorization` and roles at or
  below the returned level, role services (none by default), command accounting with `record start-stop`,
  each server assigned to a network instance
- aaa-office lab files (PYITE, Dec 2026): ldap1's groups and access rules, tacacs1's configuration, dev1's
  AAA configuration, noc1's `tacacs-probe`, the lab's dispatcher captures (Dec 24, Dec 25) and the T9 hand trial's logs on tacacs1 and dev1
