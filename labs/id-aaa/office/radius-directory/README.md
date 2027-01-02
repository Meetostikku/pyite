# RADIUS logins from the directory

## Introduction

**Where the module left off.** `aaa-primer` tells the whole story: a device asks an Authentication,
Authorization and Accounting (AAA) server who may log in, the Remote Authentication Dial-In User Service
(RADIUS) protocol, born for dial-in modem pools, carries the question, and the server reads the
people from the office directory. This lab builds the first link of that chain.

**One list of people.** RADIUS began with the idea that the security of dial-in is best handled by
managing a single database of users, as the Request for Comments (RFC) that defines it says ([RFC 2865 §1](https://www.rfc-editor.org/rfc/rfc2865.html#section-1)).
A RADIUS server with its own users file is one such database, but an office already has another: its
Lightweight Directory Access Protocol (LDAP) directory of people and groups. Keeping both means every new
hire, leaver and change of team is typed twice, and sooner or later the two lists disagree. When the
RADIUS server reads the directory instead, the change is made once, and every router login and desk port
follows. The server's job shrinks to translating: a person's groups become a privilege level on a router
and a Virtual LAN (VLAN) on a desk port.

**Where it's used today.** Windows offices run the same design. Microsoft's Network Policy Server (NPS)
is Windows Server's RADIUS server, and when it is a member of an Active Directory domain it uses the
directory as its user account database, for wireless, switch-port, dial-up and Virtual Private Network
(VPN) connections ([Microsoft: Network Policy
Server](https://learn.microsoft.com/en-us/windows-server/networking/technologies/nps/nps-top)). This lab
does it with the open-source FreeRADIUS and OpenLDAP.

**Where this lab fits.** This is the first of six labs in the `aaa-office` series, and it builds Parts 1
and 2 of `aaa-primer`. Next, `aaa-office-radius-resilient` gives radius1 a twin and protects the path
between the devices and the servers.

## Before you start

- `aaa-primer`: why an Authentication, Authorization and Accounting (AAA) server reads the directory, how a
  group becomes a reply attribute, and why a directory bind needs the password itself. This lab builds what
  its Parts 1 and 2 describe.
- `security-access-control-dot1x`: 802.1X on a switch port, with hostapd as the switch's side and
  wpa_supplicant as the laptop's.
- `ldap-directory-protect`: the Lightweight Directory Access Protocol (LDAP), LDAP over TLS (LDAPS, with
  Transport Layer Security) and checking a password with a bind.

**Lab credentials** (lab-only test values): alice `Alice-2026`, bob `Bob-2026`, carol `Carol-2026`;
radius1's service account `cn=radius,ou=services,dc=harbor,dc=test` with `Radius-2026`; the directory's
administrator `cn=admin,dc=harbor,dc=test` with `Admin-2026`.

## Scenario

Harbor's office has a directory on ldap1 and two Remote Authentication Dial-In User Service (RADIUS)
servers that know nobody: as the lab starts, radius1 and radius2 have no users file and no directory, so
they refuse every login. Today you connect radius1 to the directory, let the directory's groups decide what
each login gets, send r1's Secure Shell (SSH) logins to radius1, and then move carol to another group and
watch her desk change Virtual LAN (VLAN).

| Node | Address | Role today |
|---|---|---|
| ldap1 | 10.60.0.10 | OpenLDAP, `dc=harbor,dc=test`, LDAPS; groups netadmins, netviewers, staff, contractors |
| radius1 | 10.60.0.11 | FreeRADIUS 3.2.7; knows r1 and sw1 as clients, no users |
| radius2 | 10.60.0.12 | the same, unused until `aaa-office-radius-resilient` |
| r1 | 10.60.0.1, 10.60.1.1, 10.60.10.1 (VLAN 10), 10.60.30.1 (VLAN 30) | the router, running FRRouting (FRR); SSH with local passwords only |
| sw1 | 10.60.1.2 | the desk switch: a Linux bridge with hostapd 2.10 for 802.1X on port eth2 |
| pc1 | 10.60.10.10 and 10.60.30.10 | carol's desk laptop, with an 802.1X supplicant (wpa_supplicant) |
| noc1 | 10.60.0.20 | the network team's machine, with `try-login USER PASS HOST [CMD]` |

| Person | Groups on ldap1 |
|---|---|
| alice | netadmins, staff |
| bob | netviewers, staff |
| carol | staff |
| dave | contractors |

## Concepts for this lab

### FreeRADIUS reads a request in sections

FreeRADIUS runs each request through named sections of a **virtual server**, in order. Three matter
today, and the comments in radius1's `sites-available/default` describe each one:

| Section | Question it answers | Today |
|---|---|---|
| `authorize` | Who is this, and how should the password be checked? | `ldap` finds the person; you set `Auth-Type` |
| `authenticate` | Is the password right? | `Auth-Type LDAP` binds to ldap1 as the person |
| `post-auth` | What does the answer carry? | your policy adds a privilege level or a VLAN |

A request can pass through two virtual servers. An 802.1X login from sw1 arrives at `default`. It carries
the Extensible Authentication Protocol (EAP), here EAP Tunneled TLS (EAP-TTLS, Request for Comments (RFC)
5281): a Transport Layer Security (TLS) tunnel, and inside it the name and
password as the Password Authentication Protocol (PAP). FreeRADIUS hands what is inside the tunnel to a
second virtual server, `inner-tunnel` (radius1's `eap` module says `virtual_server = "inner-tunnel"`).
A router login has no tunnel and stays in `default`.

### The ldap module, in four lines

`rlm_ldap` is FreeRADIUS's LDAP module. Its configuration answers four questions:

- **Where and as whom?** `server` and `identity`: ldap1 over LDAPS, as the read-only account
  `cn=radius`. LDAPS means the directory's certificate must chain to the office's Certificate Authority
  (CA), so `tls` names the CA's certificate.
- **Who is the person?** `user`: search `ou=people` for `uid=<the name typed>`. The entry found is the
  person's Distinguished Name (DN), kept as `LDAP-UserDn`.
- **Which groups?** `group`: search `ou=groups` for a `groupOfNames` whose `member` is that DN.
- **How is the password checked?** Not by this configuration: the `Auth-Type` you choose in `authorize`.

ldap1 never hands out a password. Its access rule for `userPassword` lets the person themselves write it and
anyone else only bind with it. So radius1 checks a password the only way left: it binds as the person.
FreeRADIUS's documentation says "bind as user" works "_only_ when a `User-Password` attribute exists in the
request": PAP, including PAP inside EAP-TTLS (FreeRADIUS, LDAP authentication).

That is why pc1 uses EAP-TTLS with PAP inside, and not Protected EAP (PEAP) with the Microsoft Challenge
Handshake Authentication Protocol (MS-CHAP) version 2: MS-CHAP sends a proof made from the password, which
only the clear password or its Windows-format hash can check, and ldap1 keeps neither (FreeRADIUS, LDAP
password storage; `aaa-primer`, Part 2).

<details class="deeper"><summary>Going deeper: the same office with Active Directory</summary>

That limit belongs to this directory. With Active Directory, PEAP with MS-CHAPv2 is usual: the RADIUS
server joins the domain and a domain controller checks the proof, through Samba's winbind and `ntlm_auth`
(FreeRADIUS, LDAP authentication: "Use ntlm and winbind configuration"); Microsoft's Network Policy Server
(NPS) does the same. `aaa-office-eap-tls` replaces the password with a certificate altogether.

</details>

### Reply attributes

The device that asks, the Network Access Server (NAS), doesn't know what netadmins means. It knows reply
attributes. On a desk port, the medium is IEEE 802 (the Institute of Electrical and Electronics Engineers'
local area network (LAN) standards):

| Attribute | Number | For | Example |
|---|---|---|---|
| Management-Privilege-Level | 136 (RFC 5607) | a device login | 15: full access on r1; 1: show commands only |
| Tunnel-Type | 64 (RFC 2868) | a desk port | 13, VLAN (RFC 3580 §3.31) |
| Tunnel-Medium-Type | 65 (RFC 2868) | a desk port | 6, IEEE 802 |
| Tunnel-Private-Group-Id | 81 (RFC 2868) | a desk port | `"10"`: put the port in VLAN 10 |

Each of those attributes was made for a different job than the one it does here, which explains their
odd names. The three tunnel attributes were defined for compulsory tunneling in dial-up networks
([RFC 2868 §1](https://www.rfc-editor.org/rfc/rfc2868.html#section-1)), and RFC 3580 later gave them a
Tunnel-Type of VLAN for 802.1X ports; because Tunnel-Private-Group-ID is a string, the VLAN number
travels as text ([RFC 3580 §3.31](https://www.rfc-editor.org/rfc/rfc3580.html#section-3.31)).

Management-Privilege-Level came in 2009, because RFC 2865's Service-Type offers only two levels of
command-line access, first meant for a device's serial console, while devices now commonly have more
([RFC 5607 §1](https://www.rfc-editor.org/rfc/rfc5607.html#section-1)). What each level allows is "vendor and
implementation specific", which is why r1 needs its own role shell to give 15 and 1 their meaning. And a
device that supports the attribute but doesn't know the level it is sent MUST treat the Accept as a
Reject (RFC 5607 §6.4): a level your devices don't define locks people out rather than letting them in.

## Part 1 — The directory as the only list of users

### The idea

radius1 starts with no users file: the `files` module is not even enabled. You give it the ldap module,
then tell `authorize` that a request with a password is checked by `Auth-Type LDAP`. Without that line,
the ldap module finds alice but nothing knows how to check her password.

```show
title: "radtest alice on radius1, after Task 1"
text: "Step through one local test login: radius1 finds alice in ldap1, then checks her password with a bind."
simplifies: "The service account's own bind, when the connection opens, is left out; the group search comes in Part 2."
scene:
  type: ladder
  from: "aaa-office-radius-directory hand trial, freeradius -X on radius1 (FreeRADIUS 3.2.7)"
  parties: [{radtest: "radtest"}, {radius1: "radius1 (FreeRADIUS)"}, {ldap1: "ldap1 (OpenLDAP)"}]
simulate:
  - caption: "radtest sends an Access-Request for alice with her password, from radius1 itself (client localhost)."
    send: [{from: radtest, to: radius1, label: "Access-Request: alice"}]
  - caption: "In authorize, the ldap module searches ou=people as cn=radius and finds alice's entry."
    send: [{from: radius1, to: ldap1, label: "search (uid=alice)"}, {from: ldap1, to: radius1, label: "uid=alice,ou=people,…"}]
  - caption: "There is a User-Password and no Auth-Type yet, so your new lines set Auth-Type := ldap."
    mark: {radius1: "Auth-Type LDAP"}
  - caption: "In authenticate, the ldap module binds to ldap1 as alice, with the password she sent."
    send: [{from: radius1, to: ldap1, label: "bind as alice"}, {from: ldap1, to: radius1, label: "bind ok"}]
  - caption: "Outcome: Access-Accept. With a wrong password the bind fails, and radtest gets Access-Reject."
    send: [{from: radius1, to: radtest, label: "Access-Accept"}]
    mark: {radtest: {text: accepted, tone: ok}}
```

**Predict.** alice exists in ldap1, and the ldap module finds her. If `authorize` sets no `Auth-Type`,
does radius1 accept her, reject her, or not answer?

**Task 1.** On radius1, write the ldap module, enable it, and choose `Auth-Type LDAP` for requests with a
password, in both virtual servers:

```bash on:radius1
R=/etc/freeradius/3.0
cat > $R/mods-available/ldap <<'CONF'
ldap {
	server = 'ldaps://ldap1'
	identity = 'cn=radius,ou=services,dc=harbor,dc=test'
	password = 'Radius-2026'
	base_dn = 'dc=harbor,dc=test'
	user {
		base_dn = "ou=people,${..base_dn}"
		filter = "(uid=%{%{Stripped-User-Name}:-%{User-Name}})"
	}
	group {
		base_dn = "ou=groups,${..base_dn}"
		filter = '(objectClass=groupOfNames)'
		name_attribute = cn
		membership_filter = "(member=%{control:LDAP-UserDn})"
		cacheable_name = no
		cacheable_dn = no
	}
	options {
		chase_referrals = no
		res_timeout = 5
		srv_timelimit = 3
		net_timeout = 2
	}
	tls {
		ca_file = ${certdir}/lab/ca.crt
		require_cert = 'demand'
	}
	pool {
		start = 1
		min = 1
		max = ${thread[pool].max_servers}
		spare = 2
		uses = 0
		retry_delay = 5
		lifetime = 0
		idle_timeout = 60
	}
}
CONF
ln -sf ../mods-available/ldap $R/mods-enabled/ldap
for s in default inner-tunnel; do
  f=$R/sites-available/$s
  grep -q '^[[:space:]]*&Auth-Type := ldap' $f || sed -i -E 's/^(\s*)-ldap$/\1ldap\n\1if ((ok || updated) \&\& User-Password \&\& !control:Auth-Type) {\n\1\tupdate control {\n\1\t\t\&Auth-Type := ldap\n\1\t}\n\1}/' $f
  sed -i -E '/^\s*#\s*Auth-Type LDAP \{/,/^\s*#\s*\}/ s/^(\s*)#/\1/' $f
done
freeradius -XC | tail -1
systemctl restart freeradius
```

- `require_cert = 'demand'`: no connection unless ldap1's certificate checks out against the lab CA.
- `cacheable_name = no`: radius1 asks ldap1 for the groups at every login, instead of keeping them. Task 4
  relies on it.
- The first `sed` turns `-ldap` in `authorize` into `ldap`, followed by the rule: if the lookup worked, the
  request has a `User-Password` and no `Auth-Type` is set yet, set `Auth-Type := ldap`. The leading `-` in
  `-ldap` means "skip this module if it isn't enabled".
- The second `sed` uncomments the `Auth-Type LDAP { ldap }` block in `authenticate`.
- `freeradius -XC` reads the configuration and stops; its last line says whether it is valid.

<details class="deeper"><summary>Going deeper: the options and pool settings</summary>

The `options` and `pool` sections decide how long radius1 waits for ldap1 and how it keeps its
connections. The comments in FreeRADIUS's stock `mods-available/ldap` describe each setting:

| Setting | Stock comment says | Here | Why this value |
|---|---|---|---|
| `res_timeout` | "Seconds to wait for LDAP query to finish" | 5 | a person waits at a login prompt; r1 gives up on radius1 after 3 s anyway |
| `srv_timelimit` | "Seconds LDAP server has to process the query (server-side time limit)" | 3 | the stock value |
| `net_timeout` | "Seconds to wait for response of the server. (network failures)" | 2 | a dead ldap1 is noticed in 2 s |
| `chase_referrals` | follow an LDAP referral, an answer that says "ask that other server" (RFC 4511 §4.1.10) | no | ldap1 is the only directory and sends none |
| `pool { start }` | "Connections to create during module instantiation. If the server cannot create specified number of connections during instantiation it will exit. Set to 0 to allow the server to start without the directory being available." | 1 | radius1 refuses to start without ldap1; `aaa-office-radius-resilient` meets this |
| `min`, `spare` | connections to keep open, and to keep idle | 1, 2 | one login at a time in this office |
| `max` | "If these connections are all in use and a new one is requested, the request will NOT get a connection." | the thread pool's maximum | no request thread waits for a connection |
| `retry_delay` | "The number of seconds to wait after the server tries to open a connection, and fails. During this time, no new connections will be opened." | 5 | stock is 30; 5 lets radius1 reach ldap1 again soon after it comes back |
| `uses`, `lifetime` | uses before closing, seconds before closing; 0 means never | 0, 0 | the stock values |
| `idle_timeout` | "A connection which is unused for this length of time will be closed." | 60 | the stock value |

</details>

After the `sed`, the middle of `authorize` in `default` reads (comments and blank lines left out):

```text
	eap {
		ok = return
	}
	-sql
	ldap
	if ((ok || updated) && User-Password && !control:Auth-Type) {
		update control {
			&Auth-Type := ldap
		}
	}
	expiration
	logintime
	pap
```

`ok` or `updated` is the `ldap` module's answer: it found the person. The `eap` line returns early for an
802.1X request, so in `default` the rule meets only plain password logins.

Then test it with `radtest USER PASSWORD SERVER PORT SECRET`. Port `0` means the standard port, and
`testing123` is radius1's secret for its own local client:

```bash on:radius1
radtest alice Alice-2026 127.0.0.1 0 testing123
radtest alice Wrong-2026 127.0.0.1 0 testing123
tail -n 4 /var/log/freeradius/radius.log
```

### What happened

The right password, then a wrong one (radtest's lines about what it sent are trimmed):

```text
(0) -: Expected Access-Accept got Access-Reject
Received Access-Accept Id 59 from 127.0.0.1:1812 to 127.0.0.1:50899 length 38
	Message-Authenticator = 0x30725cddd6dab53dcebb200c63867e55
Received Access-Reject Id 223 from 127.0.0.1:1812 to 127.0.0.1:57044 length 38
	Message-Authenticator = 0x3ea3797880b794db82fe806ce0b83ebc
```

The `Expected … got Access-Reject` line belongs to the second test (radtest prints it on standard error,
first). radius1's log says why, in ldap1's words:

```text
Fri Dec 25 21:43:47 2026 : Auth: (66) Login OK: [alice] (from client localhost port 0)
Fri Dec 25 21:43:47 2026 : Auth: (67) Login incorrect (ldap: Bind credentials incorrect: Invalid credentials): [alice] (from client localhost port 0)
```

And radius1 keeps its pool connections to ldap1 open on 636, the LDAPS port
(`ss -tn state established '( dport = :636 or dport = :389 )'`):

```text
Recv-Q Send-Q Local Address:Port  Peer Address:Port
0      0         10.60.0.11:34270   10.60.0.10:636 
0      0         10.60.0.11:34026   10.60.0.10:636 
```

Nothing goes to 389, plain LDAP, where a bind would carry alice's password in the clear.

### Reading one request in debug mode

The log says what radius1 decided. Debug mode says why. `freeradius -X` runs the server in the
foreground and prints every section, module and condition for each request; radiusd(8) tells you to use
it whenever you want to understand how the server works (`freeradius` is Debian's name for `radiusd`).
The service has to stop first, because both want User Datagram Protocol (UDP) port 1812:

```bash on:radius1
systemctl stop freeradius
(timeout 8 freeradius -X > /tmp/x.log 2>&1 &)
sleep 3
radtest alice Alice-2026 127.0.0.1 0 testing123 > /dev/null
sleep 4
grep -E '^\(0\)' /tmp/x.log
systemctl start freeradius
```

- `(… &)` runs the debug server in the background; `timeout 8` stops it after 8 seconds.
- Each line about a request starts with its number; `(0)` is the first since the start, alice's.
- `systemctl start freeradius` puts the service back. Forget it, and every login in the office fails.

radtest is a small front end to radclient, FreeRADIUS's general client (radtest(1)).

<details class="deeper"><summary>Going deeper: the debug output of alice's request</summary>

The output, trimmed to the lines that decide:

```text
(0) Received Access-Request Id 197 from 127.0.0.1:47061 to 127.0.0.1:1812 length 75
(0)   User-Name = "alice"
(0)   User-Password = "Alice-2026"
(0) # Executing section authorize from file /etc/freeradius/3.0/sites-enabled/default
(0) eap: No EAP-Message, not doing EAP
(0)     [eap] = noop
(0) ldap: EXPAND (uid=%{%{Stripped-User-Name}:-%{User-Name}})
(0) ldap:    --> (uid=alice)
(0) ldap: Performing search in "ou=people,dc=harbor,dc=test" with filter "(uid=alice)", scope "sub"
(0) ldap: User object found at DN "uid=alice,ou=people,dc=harbor,dc=test"
(0)     [ldap] = ok
(0)     if ((ok || updated) && User-Password && !control:Auth-Type)  -> TRUE
(0)         &Auth-Type := LDAP
(0)   } # authorize = ok
(0) Found Auth-Type = LDAP
(0)   Auth-Type LDAP {
(0) ldap: Login attempt by "alice"
(0) ldap: Bind as user "uid=alice,ou=people,dc=harbor,dc=test" was successful
(0)     [ldap] = ok
(0) # Executing section post-auth from file /etc/freeradius/3.0/sites-enabled/default
(0) Login OK: [alice] (from client localhost port 0)
(0) Sent Access-Accept Id 197 from 127.0.0.1:1812 to 127.0.0.1:47061 length 38
```

Read it top to bottom: `authorize` finds alice's DN, your rule sets `Auth-Type := LDAP`, `authenticate`
binds as her. `[module] = code` is each module's answer; in a failing request, look at the first one you
didn't expect. Debug mode prints the password too, so use it on a test login only.

</details>

The lab's capture also ran a copy of this configuration without the `Auth-Type` rule, in `freeradius -X`,
the debug mode shown above. The lookup worked and the request failed anyway (trimmed):

```text
(0) ldap: Performing search in "ou=people,dc=harbor,dc=test" with filter "(uid=alice)", scope "sub"
(0) ldap: User object found at DN "uid=alice,ou=people,dc=harbor,dc=test"
(0)     [ldap] = ok
(0) pap: WARNING: No "known good" password found for the user.  Not setting Auth-Type
(0) pap: WARNING: Authentication will fail unless a "known good" password is available
(0)     [pap] = noop
(0)   } # authorize = ok
(0) ERROR: No Auth-Type found: rejecting the user via Post-Auth-Type = Reject
(0) Login incorrect (No Auth-Type found: rejecting the user via Post-Auth-Type = Reject): [alice] (from client localhost port 0)
(0) Sent Access-Reject Id 75 from 127.0.0.1:1812 to 127.0.0.1:38864 length 38
```

The `pap` module sets `Auth-Type` only when `authorize` found a password to compare with, and the
directory gives none. That is the answer to the prediction: a reject, with `No Auth-Type found` in
`radius.log`. Your rule picks the bind instead. The comment in the stock `default` file says the same:
uncomment these lines "and the Auth-Type LDAP section below" for PAP against a directory.

```quiz
question: "radius1 finds alice in ldap1 but has no Auth-Type for her request. Why can't the pap module check her password itself?"
choices:
  - text: "ldap1 never gives radius1 a password to compare with, so pap has nothing to check against"
    correct: true
    why: "pap needs a known good password from authorize; ldap1 lets others only bind with userPassword, never read it."
  - text: "pap is only for 802.1X logins"
    why: "PAP is the method of a plain password login such as radtest's or r1's."
  - text: "The service account typed the wrong password"
    why: "The search as cn=radius worked: the debug output shows alice's entry found."
```

## Part 2 — Groups become a role and a VLAN

### The idea

The ldap module also gives FreeRADIUS a test, `LDAP-Group == "netadmins"`, which asks ldap1 whether the
person is a `member` of that group. A policy in `policy.d/` turns the answer into reply attributes.
There are two policies, because there are two kinds of login:

- **Device logins**, in `default` and only for requests without EAP: netadmins get
  Management-Privilege-Level 15, netviewers 1, and anyone else is rejected.
- **Desk logins**, in `inner-tunnel`: contractors get VLAN 30, staff VLAN 10, anyone else is rejected.
  The policy writes the three tunnel attributes into `outer.session-state`, the outer request's saved
  state, because the inner request's own reply never reaches sw1. radius1's `default` server copies the
  session state into the final Access-Accept: its `post-auth` section has the line
  `&reply: += &session-state:`.

The order of the tests matters: alice is in netadmins and staff, so each policy checks the most specific
group first.

```show
title: "Three radtest logins after Task 2"
text: "Step through alice, bob and carol, and what radius1's device policy answers for each."
simplifies: "radtest's lines about what it sent are trimmed; the request IDs and ports are left in as printed."
scene:
  type: terminal
  host: "root@radius1"
  prompt: "#"
  from: "aaa-office-radius-directory, dispatcher capture Dec 25, radtest on radius1 (FreeRADIUS 3.2.7)"
simulate:
  - caption: "alice is in netadmins, so the policy adds Management-Privilege-Level 15 to the Accept."
    run:
      cmd: radtest alice Alice-2026 localhost 0 testing123
      out: |
        Received Access-Accept Id 167 from 127.0.0.1:1812 to 127.0.0.1:57702 length 44
        	Message-Authenticator = 0xc15a745ffb7f22bcd0fa4d6a5423a535
        	Management-Privilege-Level = 15
      hl: {"Management-Privilege-Level = 15": ok}
  - caption: "bob is in netviewers: an Accept with level 1."
    run:
      cmd: radtest bob Bob-2026 localhost 0 testing123
      out: |
        Received Access-Accept Id 208 from 127.0.0.1:1812 to 127.0.0.1:43335 length 44
        	Message-Authenticator = 0xe168da9de495be1340bfa0207fc43fe0
        	Management-Privilege-Level = 1
      hl: {"Management-Privilege-Level = 1": info}
  - caption: "carol's password is right, but she is in neither group, so the policy rejects her."
    run:
      cmd: radtest carol Carol-2026 localhost 0 testing123
      out: |
        (0) -: Expected Access-Accept got Access-Reject
        Received Access-Reject Id 239 from 127.0.0.1:1812 to 127.0.0.1:49271 length 38
        	Message-Authenticator = 0x0399b36ace0b1ec477b3ec561ad0bffe
      hl: {"Access-Reject": bad}
  - caption: "Outcome: one directory, three answers. Nothing about any person is stored on radius1."
```

**Predict.** carol's password is right. Will the device policy's `reject` in `post-auth` still refuse her?

**Task 2.** On radius1, write both policies and call each from its virtual server:

```bash on:radius1
R=/etc/freeradius/3.0
cat > $R/policy.d/harbor <<'CONF'
harbor_device_role {
	if (LDAP-Group == "netadmins") {
		update reply {
			&Management-Privilege-Level := 15
		}
	}
	elsif (LDAP-Group == "netviewers") {
		update reply {
			&Management-Privilege-Level := 1
		}
	}
	else {
		reject
	}
}
harbor_desk_vlan {
	if (LDAP-Group == "contractors") {
		update outer.session-state {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "30"
		}
	}
	elsif (LDAP-Group == "staff") {
		update outer.session-state {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "10"
		}
	}
	else {
		reject
	}
}
CONF
grep -q harbor_device_role $R/sites-available/default || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tif (!\&EAP-Message) {\n\t\tharbor_device_role\n\t}/' $R/sites-available/default
grep -q harbor_desk_vlan $R/sites-available/inner-tunnel || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tharbor_desk_vlan/' $R/sites-available/inner-tunnel
systemctl restart freeradius
radtest alice Alice-2026 127.0.0.1 0 testing123
radtest bob Bob-2026 127.0.0.1 0 testing123
radtest carol Carol-2026 127.0.0.1 0 testing123
```

- `:=` sets an attribute, replacing any value it had.
- `if (!&EAP-Message)`: an 802.1X request carries EAP-Message attributes; a router login doesn't. Without
  this test, carol's desk login would meet the device policy and be refused at the outer layer.
- Each `sed` adds the call as the first line of the first `post-auth` section in its file.

### What happened

The card above is that run. radius1's `radius.log` says which step said no for carol:

```text
Fri Dec 25 21:47:57 2026 : Auth: (53) Login OK: [alice] (from client localhost port 0)
Fri Dec 25 21:47:57 2026 : Auth: (54) Login OK: [bob] (from client localhost port 0)
Fri Dec 25 21:47:57 2026 : Auth: (55) Rejected in post-auth: [carol] (from client localhost port 0)
Fri Dec 25 21:47:57 2026 : Auth: (55) Login incorrect: [carol] (from client localhost port 0)
```

<details class="deeper"><summary>Going deeper: carol's request in debug mode</summary>

Part 1's debug run with carol, from `post-auth` on (trimmed). Each `LDAP-Group` test is one search for a
group with her DN as a `member`, escaped for the filter (`\3d` is `=`, `\2c` is `,`; RFC 4515 §3):

```text
(0)   post-auth {
(0)     if (!&EAP-Message)  -> TRUE
(0)       policy harbor_device_role {
(0)         if (LDAP-Group == "netadmins") {
(0)         Searching for user in group "netadmins"
(0)           Performing search in "ou=groups,dc=harbor,dc=test" with filter "(&(cn=netadmins)(objectClass=groupOfNames)(member=uid\3dcarol\2cou\3dpeople\2cdc\3dharbor\2cdc\3dtest))", scope "sub"
(0)           Search returned no results
(0)         User is not a member of "netadmins"
(0)         elsif (LDAP-Group == "netviewers") {
(0)         User is not a member of "netviewers"
(0)         else {
(0)           [reject] = reject
(0)       } # policy harbor_device_role = reject
(0)   } # post-auth = reject
(0) Using Post-Auth-Type Reject
```

Her bind had worked; `reject` in `post-auth` turns it into an Access-Reject.

</details>

Every reply also carries a Message-Authenticator: radius1 signs what it sends.

`reject` in `post-auth` turns an accepted password into an Access-Reject: checking who you are and deciding
what you may do are separate steps, and either can say no. carol can still log in at a desk, because her
desk login goes through `inner-tunnel` and meets the other policy.

**Explore in the Runs tab.** After Task 2, each run makes pc1 log in again as carol (an 802.1X
re-authentication) and says which desk VLAN's gateway answers. Run once with the lever **carol's desk
group (ldap1)** on **staff (VLAN 10)**, and pin it. Switch to **contractors (VLAN 30)** and run again. Expect
the first run to show the VLAN 10 gateway answering and the second the VLAN 30 gateway. The lever changes
`cn=staff` and `cn=contractors` on ldap1 as the directory's administrator; nothing on radius1 or sw1
changes. Leave it on contractors, or do Task 4, before you check.

```quiz
question: "alice is in netadmins and staff. Which device level does she get, and why?"
choices:
  - text: "15, because the device policy tests netadmins first and stops at the first match"
    correct: true
    why: "if / elsif takes the first true branch; staff isn't a device group at all."
  - text: "1, because staff is a lower group"
    why: "staff is only tested by the desk policy, and the device policy never mentions it."
  - text: "She is rejected, because she is in two groups"
    why: "Being in more groups is normal; the policy decides by the order of its tests."
```

## Part 3 — r1 asks radius1

### The idea

r1 is a Linux router, so its SSH logins go through Pluggable Authentication Modules (PAM). `/etc/pam.d/sshd`
is a list of modules, read top to bottom for each phase (`auth`, `account`, `session`). You put
`pam_radius_auth.so` first in `auth`, with a control value that says what each result means
(pam.conf(5)):

| pam_radius result | Control | Means |
|---|---|---|
| success (Access-Accept) | `done` | logged in; stop here |
| `authinfo_unavail` (no server answered) | `ignore` | fall through to the local password, `pam_unix` |
| anything else, such as Access-Reject | `die` | refused; stop here |

A reject is final, so a "no" from the directory never falls through to a local password. Only silence
does, and `aaa-office-break-glass` builds on that.

`pam_radius_auth.conf` lists the servers: address, shared secret, timeout in seconds (pam_radius). The
option `privilege_level` makes pam_radius read Management-Privilege-Level from the Access-Accept and put
`Privilege=<level>` in the login's environment (pam_radius source, release 3.0.0). r1's login shell for the
network team reads it: 15 gets FRR's full command shell, `vtysh`, and anything else show commands only.

```show
title: "bob logs in to r1"
text: "Step through one SSH login from noc1, and how the level in the Accept becomes bob's shell."
simplifies: "The SSH exchange is one message each way; radius1's directory lookups are one step (Parts 1 and 2)."
scene:
  type: ladder
  from: "aaa-office-radius-directory: r1 pam.d/sshd, pam_radius 3.0.0, radius1 policy"
  parties: [{noc1: "noc1 (try-login)"}, {r1: "r1 (sshd, PAM)"}, {radius1: "radius1"}]
simulate:
  - caption: "bob opens SSH to r1 and types his directory password. r1 holds no password for him."
    send: [{from: noc1, to: r1, label: "SSH: bob, Bob-2026"}]
  - caption: "pam_radius, first in the auth stack, sends an Access-Request with r1's shared secret."
    send: [{from: r1, to: radius1, label: "Access-Request: bob (PAP)"}]
  - caption: "radius1 binds as bob, finds netviewers and answers with level 1."
    send: [{from: radius1, to: r1, label: "Access-Accept, level 1"}]
    mark: {radius1: "netviewers → 1"}
  - caption: "success=done: PAM stops there. privilege_level puts Privilege=1 into bob's session."
    mark: {r1: "Privilege=1"}
  - caption: "Outcome: bob's shell is the viewer shell. configure terminal is refused; show commands work."
    send: [{from: r1, to: noc1, label: "privilege 1 (viewer)"}]
    mark: {noc1: {text: "viewer", tone: warn}}
```

**Predict.** bob types his password wrong. Does r1 try his local account next?

**Task 3.** On r1, name radius1 and r1's shared secret, and put pam_radius first for sshd:

```bash on:r1
echo '10.60.0.11 r1-lab-secret 3' > /etc/pam_radius_auth.conf; chmod 600 /etc/pam_radius_auth.conf
cat > /etc/pam.d/sshd <<'PAM'
auth     [success=done authinfo_unavail=ignore default=die]  pam_radius_auth.so privilege_level
auth     required  pam_unix.so
account  required  pam_unix.so
session  required  pam_unix.so
session  optional  pam_radius_auth.so
PAM
```

- `r1-lab-secret` is the secret radius1's `clients.conf` has for r1 (10.60.0.1); `3` is the timeout.
- `chmod 600`: only root may read the file, because it holds the secret.
- The `session` line lets pam_radius see the session start and end; it is `optional`, so it never blocks
  a login.

sshd reads `/etc/pam.d/sshd` at each new login, so no restart is needed. On noc1, log in as each of them:

```bash on:noc1
try-login alice Alice-2026 r1 "show running-config" | head -15
try-login bob Bob-2026 r1 "configure terminal"
try-login carol Carol-2026 r1 "show version"
```

### What happened

alice, at privilege 15, gets FRR's running configuration:

```text
Building configuration...

Current configuration:
!
frr version 10.4.1_git
frr defaults traditional
hostname r1
service integrated-vtysh-config
!
interface eth1
 description sw1 uplink: switch management (untagged)
 ip address 10.60.1.1/24
…
```

bob, at privilege 1, gets the viewer shell's refusal; carol, whom radius1 rejects, doesn't get in at all:

```text
% privilege 1 (viewer): only show commands are allowed
carol@r1: Permission denied (password,keyboard-interactive).
```

So the answer to the prediction is no: Access-Reject means `default=die`, and `pam_unix` never runs. The
accounts alice and bob do exist on r1, with no password of their own and the role shell: Linux has to
know a name before sshd accepts a login. RADIUS decides whether the login works and how much it may do.

```quiz
question: "radius1 answers Access-Reject for alice. What does r1's PAM stack do?"
choices:
  - text: "Refuses the login at once: default=die stops the stack"
    correct: true
    why: "A reject is not success or authinfo_unavail, so it falls under default=die (pam.conf(5))."
  - text: "Tries alice's local password with pam_unix"
    why: "Only authinfo_unavail, no server answering, is ignored and passes on to pam_unix."
  - text: "Logs her in as a viewer, with no level"
    why: "A reject never reaches the shell; only an Accept without a level would give the viewer shell."
```

## Part 4 — A group change moves a desk

### The idea

carol's laptop, pc1, logs in to sw1's port with 802.1X. sw1, the authenticator, passes the EAP messages to
radius1 inside RADIUS. pc1 sends an outer name of `anonymous` (its `anonymous_identity`), checks radius1's
certificate, and only then sends `carol` and her password, as PAP inside the TLS tunnel. radius1's
Access-Accept carries the three tunnel attributes, and the port joins that VLAN.

Why the two names? Before the method is even chosen, the laptop says who it is in an EAP identity message in
plain text, which anyone on the wire can read. RFC 5281 sets the goal that the user's identity "must not be
observable" on the way to a trusted server, and so a TTLS client SHOULD send a placeholder such as
"anonymous" first, keeping the real name for inside the tunnel ([RFC 5281 §2,
§7.3](https://www.rfc-editor.org/rfc/rfc5281.html#section-7.3)).

The placeholder may still carry a realm, as in "anonymous@myisp.com", so a proxy knows where to forward the
login. The cost is that sw1 learns only "anonymous"; the accounting lab later makes radius1 send the real
name back.

**A lab deviation.** A real switch sets the port's VLAN from the Accept in its own 802.1X code. hostapd's
wired driver, the 802.1X side of sw1 here, can't create VLAN interfaces (in the trial it logged
`could not add dynamic VLAN interface for vlan=10`). So sw1 runs a small script: when hostapd reports a
login, it reads Tunnel-Private-Group-Id from the last Access-Accept in hostapd's log and sets the port's
VLAN with `bridge vlan`.

```show
title: "carol's desk login after she moves to contractors"
text: "Step through one 802.1X re-authentication: the outer name, the tunnel, and the VLAN in the Accept."
simplifies: "The EAP-TTLS exchange is several round trips; it is drawn as one step for the tunnel and one inside it."
scene:
  type: ladder
  from: "aaa-office-radius-directory trial: wpa_cli on pc1, hostapd -dd on sw1, radius.log"
  parties: [{pc1: "pc1 (wpa_supplicant)"}, {sw1: "sw1 (hostapd)"}, {radius1: "radius1"}, {ldap1: "ldap1"}]
simulate:
  - caption: "pc1 starts again. Its outer identity is anonymous; sw1 wraps each EAP message in an Access-Request."
    send: [{from: pc1, to: sw1, label: "EAP Response: anonymous"}, {from: sw1, to: radius1, label: "Access-Request (EAP)"}]
  - caption: "pc1 and radius1 build the TLS tunnel; pc1 checks radius1's certificate against the office CA."
    send: [{from: radius1, to: pc1, label: "EAP-TTLS: TLS handshake"}]
  - caption: "Inside the tunnel: carol and her password, as PAP. inner-tunnel binds as carol and asks for her groups."
    send: [{from: radius1, to: ldap1, label: "bind as carol; groups?"}, {from: ldap1, to: radius1, label: "contractors"}]
    mark: {radius1: "contractors → 30"}
  - caption: "The Access-Accept carries Tunnel-Type VLAN, Tunnel-Medium-Type 802 and Tunnel-Private-Group-Id 30."
    send: [{from: radius1, to: sw1, label: "Access-Accept, VLAN 30",
            pdu: {proto: RADIUS Access-Accept, Tunnel-Type: "13 (VLAN)", Tunnel-Medium: "6 (IEEE 802)", Tunnel-Group-Id: "30"}, new: [Tunnel-Group-Id]}]
  - caption: "sw1 sends EAP Success to pc1, and its port script puts eth2 in VLAN 30."
    send: [{from: sw1, to: pc1, label: "EAP Success"}]
    mark: {sw1: "eth2: VLAN 30"}
  - caption: "Outcome: pc1 reaches r1 at 10.60.30.1 and no longer at 10.60.10.1. Only the directory changed."
    mark: {pc1: {text: "VLAN 30", tone: ok}}
```

**Predict.** After you move carol, pc1 is still logged in, in VLAN 10. When does the change reach her desk?

**Task 4.** On ldap1, as the directory's administrator, move carol from staff to contractors:

```bash on:ldap1
ldapmodify -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: cn=staff,ou=groups,dc=harbor,dc=test
changetype: modify
delete: member
member: uid=carol,ou=people,dc=harbor,dc=test

dn: cn=contractors,ou=groups,dc=harbor,dc=test
changetype: modify
add: member
member: uid=carol,ou=people,dc=harbor,dc=test
LDIF
```

- `-x -D … -w …`: a simple bind as the administrator; `-H ldapi:///` talks to slapd over its local socket.
- Each block names a group (`dn:`) and one change: `delete:` or `add:` of a `member` value
  (ldapmodify(1)).

Then make pc1 log in again, and see where it landed:

```bash on:pc1
wpa_cli -i eth1 reauthenticate
sleep 5
wpa_cli -i eth1 status
ping -c 2 -W 1 10.60.30.1
```

`wpa_cli reauthenticate` makes wpa_supplicant run the 802.1X login again on a port that is already open.

```bash on:sw1
tail -n 2 /var/log/port-auth.log
bridge vlan show dev eth2
```

### What happened

pc1's status after the login (trimmed):

```text
key_mgmt=IEEE 802.1X (no WPA)
wpa_state=COMPLETED
Supplicant PAE state=AUTHENTICATED
suppPortStatus=Authorized
EAP state=SUCCESS
selectedMethod=21 (EAP-TTLS)
eap_tls_version=TLSv1.2
EAP TLS cipher=ECDHE-RSA-AES256-GCM-SHA384
EAP-TTLSv0 Phase2 method=PAP
```

Method 21 is EAP-TTLS, with PAP inside a TLS 1.2 tunnel. After the move, hostapd's log holds the
Accept's tunnel attributes (`grep -A8 'Attribute 64' /var/log/hostapd.log` on sw1), with the values in
hexadecimal: `0d` is 13 (VLAN), `06` is 6 (IEEE 802), and `3330` the text `30`:

```text
   Attribute 64 (Tunnel-Type) length=6
      Value: 0000000d
   Attribute 65 (Tunnel-Medium-Type) length=6
      Value: 00000006
   Attribute 81 (Tunnel-Private-Group-Id) length=4
      Value: 3330
```

After the move, the port script and the bridge:

```text
port              vlan-id  
eth1              1 PVID Egress Untagged
                  10
                  30
eth2              30 PVID Egress Untagged
br0               1 PVID Egress Untagged
10:46:14 eth2 CTRL-EVENT-EAP-SUCCESS2 02:00:00:00:00:10 vlan=30
10:46:14 eth2 AP-STA-CONNECTED 02:00:00:00:00:10 vlan=30
```

eth2 is now an untagged member of VLAN 30, and its Port VLAN ID (PVID) is 30; the uplink eth1 carries 10
and 30 tagged. radius1's log names both
identities of one login, the inner and the outer:

```text
Thu Dec 24 10:46:14 2026 : Auth: (16)   Login OK: [carol] (from client sw1 port 0 via TLS tunnel)
Thu Dec 24 10:46:14 2026 : Auth: (16) Login OK: [anonymous] (from client sw1 port 0 cli 02-00-00-00-00-10)
```

Just before those lines, radius1 logged a warning about sw1 (trimmed):

```text
Error: BlastRADIUS check: Received packet without Proxy-State.
Error: Setting "limit_proxy_state = true" for client sw1
Error: The packet contains Message-Authenticator.
Error: Please set "require_message_authenticator = true" for client sw1
```

sw1 signs its requests, but its `clients.conf` entry doesn't require it. FreeRADIUS notices and asks for
the setting; `aaa-office-radius-resilient` turns it on.

The answer to the prediction: at her next login. RADIUS answers when asked, so the change waited for pc1's
re-authentication. hostapd re-authenticates on its own every `eap_reauth_period` seconds, 3600 on sw1. To
act sooner, the server can send the switch a Disconnect-Request, which ends the session so that the laptop
has to log in again, or a Change of Authorization (CoA), which changes the session in place (RFC 5176).
`aaa-office-accounting` sends the first.

```quiz
question: "carol was moved to contractors at 10:00. sw1 re-authenticates every hour, and her last login was 09:30. When is pc1 in VLAN 30?"
choices:
  - text: "At her next login, about 10:30, unless something ends her session sooner"
    correct: true
    why: "radius1 reads the group only when a login asks; the open session keeps its VLAN until then."
  - text: "At 10:00, as soon as ldap1 changes"
    why: "ldap1 doesn't tell radius1 or sw1 anything; nobody asks until the next login."
  - text: "Never, until radius1 is restarted"
    why: "cacheable_name = no: radius1 asks ldap1 for the groups at every login."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: what the lab does differently from a real office</summary>

- **sw1's VLAN script.** hostapd's wired driver can read the VLAN from the Accept but can't make VLAN
  interfaces, so a script reads the last Access-Accept in hostapd's debug log and sets the port with
  `bridge vlan`. A real switch does this in its own 802.1X code.
- **Certificates.** ldap1's lab CA hands each server its key over a web service on port 8001; a real
  server makes its own key and sends only a signing request.
- **r1's role shell** is a small lab script that reads `Privilege`. Routers with their own AAA code map
  Management-Privilege-Level to their own privilege levels.

</details>

## Summary

- You connected radius1 to the directory and gave it no users of its own, so ldap1 is the only list of
  people.
- FreeRADIUS runs a request through sections: one finds the person, one checks the password, and one decides
  what the answer carries.
- radius1 checks a password by binding to ldap1 as the person, because ldap1 never hands a password out.
  That needs the password itself, which is why the desk login uses PAP inside EAP-TTLS.
- Finding a person is not enough. Without a rule that picks the check, radius1 finds alice and still rejects
  her.
- A right password and a permitted login are separate steps: carol's password is correct, and the device
  policy still refuses her on r1.
- Groups become reply attributes. On r1 a group becomes a privilege level that the login shell reads; on sw1
  it becomes a VLAN, carried in three tunnel attributes.
- On r1 a reject is final, and only silence from the RADIUS server falls through to the local password.
- radius1 reads the groups at every login, so a group change reaches a desk at its next login and not
  before.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Virtual server | a named set of sections in FreeRADIUS that a request runs through; the desk login passes through two | FreeRADIUS reads a request in sections |
| Auth-Type | the FreeRADIUS setting that says how a request's password is checked | FreeRADIUS reads a request in sections |
| rlm_ldap | FreeRADIUS's LDAP module, which finds the person and their groups in the directory | The ldap module, in four lines |
| Distinguished Name (DN) | the full name of a directory entry, used here for the bind and for group membership | The ldap module, in four lines |
| Reply attribute | a value in the answer that tells the device what to do | Reply attributes |
| Management-Privilege-Level | the reply attribute for a device login: 15 is full access on r1, 1 is show commands only | Reply attributes |
| Tunnel-Private-Group-Id | the reply attribute that carries the VLAN number, as text | Reply attributes |
| Debug mode | FreeRADIUS in the foreground, printing every section, module and condition for each request | Part 1 — The directory as the only list of users |
| Pluggable Authentication Modules (PAM) | the list of modules, read top to bottom, that decides an SSH login on r1 | Part 3 — r1 asks radius1 |
| Outer identity | the placeholder name a laptop sends in plain text before the tunnel exists, here anonymous | Part 4 — A group change moves a desk |

## Verify

```console
labctl check aaa-office-radius-directory
```

## Security lens

- **One place to remove a person.** With no users file, taking someone out of the directory's groups
  ends their next router and desk login. Look for leftovers: `ls /etc/freeradius/3.0/mods-enabled/` on
  radius1 should not list `files`.
- **A read-only service account.** `cn=radius` can search people and groups but never read a password.
  If someone steals radius1's configuration, they learn that account and the shared secrets, not the
  office's passwords. Keep `mods-available/ldap` and `clients.conf` readable by FreeRADIUS only.
- **Certificates checked both ways.** radius1 demands ldap1's certificate (`require_cert = 'demand'`), and
  pc1 checks radius1's (`domain_match` in its `wired.conf`). Without them, a fake server could collect
  passwords, since PAP inside the tunnel is the password itself.
- **The path to r1 is plain RADIUS.** Only the password is hidden on the wire; a forged reply is the
  BlastRADIUS attack. `aaa-office-radius-resilient` requires a Message-Authenticator and adds RadSec.

## Further consideration

1. alice is in both netadmins and staff. What would change if the office wanted a netadmin's desk to land
   in a management VLAN of its own?
2. erin is in no group at all. Her password is right. Which part of radius1's configuration refuses her
   on r1, and which at a desk, and why is it better that both say no?

## Reference

- [RFC 2865: RADIUS](https://www.rfc-editor.org/rfc/rfc2865.html): Access-Request, Access-Accept and
  Access-Reject, the shared secret; §1 a single database of users (Introduction)
- [RFC 2868: RADIUS attributes for tunnel protocol support](https://www.rfc-editor.org/rfc/rfc2868.html):
  Tunnel-Type (64), Tunnel-Medium-Type (65), Tunnel-Private-Group-ID (81); §1 compulsory tunneling in
  dial-up networks
- [RFC 3580: IEEE 802.1X RADIUS usage guidelines](https://www.rfc-editor.org/rfc/rfc3580.html): §3.31 VLAN
  assignment with Tunnel-Type 13 and Tunnel-Medium-Type 802, the VLAN ID encoded as a string
- [RFC 5281: EAP-TTLS](https://www.rfc-editor.org/rfc/rfc5281.html): the outer tunnel and PAP inside it; §2
  identity not observable, §7.3 "anonymous" as the outer identity, with a realm for routing
- [RFC 5607: RADIUS authorization for NAS management](https://www.rfc-editor.org/rfc/rfc5607.html):
  Management-Privilege-Level (attribute 136); §1 Service-Type's two console-era levels, §6.4 levels
  vendor and implementation specific, an unknown level treated as a Reject
- [FreeRADIUS 3.2: LDAP authentication](https://freeradius.org/documentation/freeradius-server/3.2.8/concepts/modules/ldap/authentication.html):
  bind as the user works only with PAP, including EAP-TTLS with PAP
- [FreeRADIUS 3.2: LDAP password storage](https://freeradius.org/documentation/freeradius-server/3.2.8/concepts/modules/ldap/password_storage.html):
  which methods can be checked against which stored passwords
- [pam_radius](https://github.com/FreeRADIUS/pam_radius): `pam_radius_auth.conf` (server, secret,
  timeout), USAGE and the 3.0.0 source (`privilege_level`, `Privilege=` in the PAM environment)
- [pam.conf(5)](https://man7.org/linux/man-pages/man5/pam.conf.5.html): control values `done`, `die`,
  `ignore`, `authinfo_unavail`
- [ldapmodify(1), OpenLDAP](https://www.openldap.org/software/man.cgi?query=ldapmodify): `-x`, `-D`, `-w`,
  `-H`, LDIF `changetype: modify`
- [FreeRADIUS 3.2: LDAP authentication, Active Directory](https://freeradius.org/documentation/freeradius-server/3.2.8/concepts/modules/ldap/authentication.html):
  Active Directory doesn't return the password over LDAP; MS-CHAP against it goes through ntlm and winbind
- [Microsoft: Network Policy Server](https://learn.microsoft.com/en-us/windows-server/networking/technologies/nps/nps-top):
  Windows Server's RADIUS server, PEAP-MS-CHAP v2 against Active Directory; a domain member uses the
  directory as its user account database, for wireless, switch, dial-up and VPN connections (Introduction)
- [RFC 5176: Dynamic Authorization Extensions to RADIUS](https://www.rfc-editor.org/rfc/rfc5176.html): Disconnect
  and CoA
- [radiusd(8)](https://freeradius.org/radiusd/man/radiusd.html): `-X`, debugging mode; `-C`, check the
  configuration and exit
- [radtest(1)](https://freeradius.org/radiusd/man/radtest.html) and
  [radclient(1)](https://freeradius.org/radiusd/man/radclient.html): test requests from the command line
- [RFC 4511: LDAP](https://www.rfc-editor.org/rfc/rfc4511.html): §4.1.10 referrals
- [RFC 4515: LDAP search filters](https://www.rfc-editor.org/rfc/rfc4515.html): §3 escaping in a filter
- [hostapd.conf (w1.fi)](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): `driver=wired`,
  `eap_reauth_period`, dynamic VLANs
- [wpa_supplicant (w1.fi)](https://w1.fi/wpa_supplicant/): `wpa_cli reauthenticate`, EAP-TTLS with
  `phase2="auth=PAP"`, `anonymous_identity`
- aaa-office lab files (PYITE, Dec 2026): radius1's `clients.conf`, `eap` module and stock
  `sites-available/default` and `mods-available/ldap` comments (FreeRADIUS 3.2.7), ldap1's access rules, r1's role shell, sw1's port script
