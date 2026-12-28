# One audit trail for the office

## Before you start

- `iam-ops-lifecycle`: the office, its people, and how each system trusts `dc1`. This lab starts there.
- `iam-primer`, Part 4 ("The audit trail: who did what, when, and where"): what a record must say, and
  why one log server and one clock.
- `logs-journal-syslog`: rsyslog, facilities and severities, and forwarding.

**Lab credentials** (lab-only test values): bob `Bob-2026`; Keycloak's master admin `admin`, `Admin-Lab-2026`.

## Scenario

A help desk ticket arrives at Harbor: "Someone's account keeps failing to sign in. Is it an attack? And
which ticket was bob's change on r1 this morning for?" Every system keeps its own records on its own
disk. Today you bring the office's sign-in and change records to `log1`, then answer from `log1` alone.

Every 30 seconds, `ws1` plays a working day (lab plumbing, `office-day`): bob signs in to `app1` and
looks at `r1`, carol signs in to `srv1` and joins the Wi-Fi, and an old script or device keeps trying a
password that no longer works.

| Node | Address | Role today |
|---|---|---|
| `dc1` | 10.60.0.11 | Samba 4.22.11 Active Directory (AD) Domain Controller (DC) for `ad.harbor.test`: the directory and the Key Distribution Center (KDC) |
| `idp` | 10.60.0.10 | Keycloak 26.8.4, realm `harbor`, reading `dc1` over LDAPS (the Lightweight Directory Access Protocol over Transport Layer Security) |
| `app1` | 10.60.0.21 | the intranet, an OpenID Connect (OIDC) client of Keycloak |
| `srv1` | 10.60.0.22 | a Linux server in the domain: System Security Services Daemon (SSSD), and Secure Shell (SSH) logins with a Kerberos ticket |
| `ws1` | 10.60.0.31 | a staff workstation, where the office's day runs |
| `radius1` | 10.60.0.41 | FreeRADIUS, the Remote Authentication Dial-In User Service (RADIUS) server for the Wi-Fi |
| `tacacs1` | 10.60.0.42 | tac_plus-ng, the Terminal Access Controller Access-Control System Plus (TACACS+) server for router logins |
| `r1` | 10.60.0.1 | the office router, SR Linux 25.10.1, logins and command accounting through `tacacs1` |
| `log1` | 10.60.0.50 | rsyslog: the office's log server, empty at the start |
| `sw1` | | the office switch |

## Concepts for this lab

### One trail, kept away from the hosts

The National Institute of Standards and Technology (NIST) Special Publication (SP) 800-92, the Guide to
Computer Security Log Management, describes hosts that make logs and log servers that receive the logs
or copies of them. NIST SP 800-53's audit and accountability (AU) family (`iam-primer`, Part 4) asks for
records with enough content (AU-3), reviewed (AU-6), with good timestamps (AU-8), and protected from
change and deletion (AU-9).

<details class="deeper"><summary>Going deeper: why one trail</summary>

Why: one question needs pieces from several systems, best searched in one place, and a record kept only
on the machine it describes can be lost with it, or edited by whoever took it over.

</details>

### Syslog over the network, and one file per host

Each host sends its syslog messages over the network to `log1`, which files them in one file per
sender (Task 1).

**Why the transport can change.** Request for Comments (RFC) 5424, the syslog standard, separates a
message's content from its transport, which is mapped separately ([RFC 5424
§1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1)). That is why this lab can move dc1 from the
Transmission Control Protocol (TCP) to Transport Layer Security (TLS) in Part 8 and keep the same lines. The
Background section tells where syslog came from.

<details class="deeper"><summary>Going deeper: syslog's transports, and one file per host</summary>

A syslog message carries, among other fields, a TIMESTAMP and a HOSTNAME, the machine that "originally
sent" it (Request for Comments (RFC) 5424 §6.2). rsyslog receives messages over the User Datagram
Protocol (UDP) with the `imudp` module and over the Transmission Control Protocol (TCP) with `imtcp`,
both on port 514 here (RFC 5426 for UDP, RFC 6587 for TCP). Senders choose the transport: in a
forwarding rule, one `@` before the host name means UDP, two `@@` mean TCP. rsyslog's own manual calls
the UDP transport "extremely lossy but standard" (rsyslog.conf(5)).

rsyslog's `omfile` action can take a `dynaFile`: "for each message, the file name is generated based on
the given template". With `%HOSTNAME%` in the template, `dc1`'s lines land in `/var/log/office/dc1.log`.

</details>

<details class="deeper"><summary>Going deeper: one clock for every record</summary>

### One clock

Each host stamps a record with its own clock, so a wrong clock makes wrong timestamps (SP 800-92). AU-8
asks for timestamps in Coordinated Universal Time (UTC) or with a stated offset. rsyslog's `timereported`
property "captures the timestamp present in the original message header": the sender's clock. Here all
nodes are containers on one virtual machine, and time namespaces don't virtualize `CLOCK_REALTIME`
(time_namespaces(7)), so all read one clock. In a real office, the Network Time Protocol (NTP) does that.

</details>

### What each source can tell you, and what it can't

| Source | Tells you | Can't tell you |
|---|---|---|
| Samba's authentication audit on `dc1` | every sign-in the DC checks: which protocol, which account, success or failure, the address that asked | which person sat behind the program that asked |
| `sshd` on `srv1` | who logged in, how (password or ticket), from which address | what `dc1` decided: a ticket is checked with `srv1`'s own key |
| tac_plus-ng accounting on `tacacs1` | each command typed on `r1`, by whom, from where | whether the router really applied it |
| Keycloak's events on `idp` | web sign-ins and failures, the client, the error; with admin events, changes to the realm | whether the person at the browser is the account's owner |

The last column is why you need all four.

## Part 1 — One server for the whole office

### The idea

First `log1` must listen and file what arrives. The card shows the records one round of the office's
day leaves.

```show
title: "One round of the office's day, and who records it"
text: "Step through one 30-second round of office-day on ws1, and see which system writes a record for each sign-in."
simplifies: "Chips name the event, not the log line each program writes; your log1 shows the real lines. radius1's own records join the trail in Part 5."
scene:
  type: lanes
  from: "configs ws1.sh office-day, idp, radius1, tacacs1; log1 records in capture 20261224-040805"
  lanes: [{dc1: "dc1 (AD)"}, {idp: "idp (Keycloak)"}, {srv1: "srv1 (sshd)"}, {tacacs1: "tacacs1"}]
  slots: [{bob: "bob opens app1"}, {carol: "carol on srv1"}, {dave: "old script on app1"}, {wifi: "carol on Wi-Fi"}, {r1: "bob looks at r1"}]
simulate:
  - caption: "bob opens app1. Keycloak signs him in, and checks his password with an LDAP bind as bob at dc1. Two records, on two machines."
    pins: {now: bob}
    mark: {idp.bob: {text: web sign-in, tone: ok}, dc1.bob: {text: bind from idp, tone: ok}}
  - caption: "carol gets a ticket from the KDC on dc1, then logs in to srv1 with it. srv1 never asks dc1: it reads the ticket with its own key."
    pins: {now: carol}
    mark: {dc1.carol: {text: Kerberos sign-in, tone: ok}, srv1.carol: {text: SSH accepted, tone: ok}}
  - caption: "The old script tries app1 with a password that no longer works. Keycloak records a failure, and so does dc1, for the bind."
    pins: {now: dave}
    mark: {idp.dave: {text: failed sign-in, tone: bad}, dc1.dave: {text: failed bind, tone: bad}}
  - caption: "carol joins the Wi-Fi. radius1 checks her password with a bind as carol, so dc1 records a bind from radius1's address."
    pins: {now: wifi}
    mark: {dc1.wifi: {text: bind from radius1, tone: info}}
  - caption: "bob logs in to r1 and runs a show command. tacacs1 checks his password at dc1, and records the command r1 reports."
    pins: {now: r1}
    mark: {dc1.r1: {text: bind from tacacs1, tone: info}, tacacs1.r1: {text: command record, tone: ok}}
  - caption: "Outcome: five sign-ins, nine records, four machines. dc1 sees nearly everything but from the services' addresses; only the services know the person's context."
```

**Predict.** `dc1` records a bind for bob's sign-in to `app1`. Whose address does that record carry: `ws1`,
where bob sits, or `idp`?

**Task 1.** On `log1`, make rsyslog receive syslog on port 514 over UDP and TCP, and file each sender's
messages in `/var/log/office/<host>.log`:

```bash on:log1
cat > /etc/rsyslog.d/10-office.conf <<'CONF'
module(load="imudp")
input(type="imudp" port="514")
module(load="imtcp")
input(type="imtcp" port="514")
template(name="office-per-host" type="string" string="/var/log/office/%HOSTNAME%.log")
if $fromhost-ip != "127.0.0.1" then {
  action(type="omfile" dynaFile="office-per-host")
  stop
}
CONF
mkdir -p /var/log/office
rsyslogd -N1
systemctl enable rsyslog; systemctl restart rsyslog
ss -lntup | grep ':514 '
```

- `imudp`, `imtcp`: the UDP and TCP inputs, each listening on port 514.
- `%HOSTNAME%`: the property that "captures the hostname transmitted within the syslog message" (rsyslog
  docs), so each sender gets its own file.
- `if $fromhost-ip != "127.0.0.1"`: only network messages; local inputs "use 127.0.0.1 in this property".
- `omfile` with `dynaFile`: write to the file the template names. `stop` keeps these lines out of `log1`'s
  own files.
- `rsyslogd -N1`: check the configuration only (rsyslogd(8)). `ss -lntup`: listening TCP and UDP
  sockets, with the owning process (ss(8)).

### What happened

```bash on:log1
ss -lntup | grep ':514 '
```

Look for a `udp` and a `tcp` line owned by `rsyslogd`, both on port 514.

<details class="deeper"><summary>Going deeper: what Keycloak sent before log1 listened</summary>

Only `idp` already sends to `log1`, over UDP, since the lab started (Part 4). Until now those messages
were dropped, and Keycloak never knew: the "lossy" in rsyslog's manual.

</details>

```bash on:log1
ls -la /var/log/office/
```

After a minute, look for `idp.log`. This lab's capture was taken with every task done, so it also shows
the senders you add in Parts 2 and 3:

```text
total 76
drwxr-xr-x 2 root root  4096 Dec 24 14:07 .
drwxr-xr-x 1 root root  4096 Dec 24 14:07 ..
-rw-r--r-- 1 root root 12159 Dec 24 14:08 dc1.log
-rw-r--r-- 1 root root  6045 Dec 24 14:08 idp.log
-rw-r--r-- 1 root root    63 Dec 24 14:07 log1.log
-rw-r--r-- 1 root root  1690 Dec 24 14:08 srv1.log
-rw-r--r-- 1 root root 34643 Dec 24 14:07 tacacs1.log
```

```quiz
question: "Keycloak sent its log to log1 over UDP before anything listened there. What happened to those messages?"
choices:
  - text: "They were lost: UDP has no connection and no acknowledgment, so Keycloak never knew"
    correct: true
    why: "RFC 5424 has no delivery acknowledgment, and rsyslog calls the UDP transport extremely lossy. Over TCP, the sender would at least have seen the connection refused."
  - text: "log1 queued them and wrote them when rsyslog started"
    why: "Nothing on log1 received them; a closed UDP port drops what arrives."
  - text: "Keycloak kept them and sent them again later"
    why: "A UDP sender doesn't know a message was lost, so it has nothing to send again."
```

## Part 2 — The domain controller's authentication audit

### The idea

`dc1` checks most passwords in the office: Kerberos sign-ins at its KDC, and LDAP binds from Keycloak,
`radius1` and `tacacs1`. Samba logs each check under the `auth_audit` debug class; level 3 gives both
failures and successes (smb.conf(5)).

<details class="deeper"><summary>Going deeper: the audit classes and their levels</summary>

smb.conf(5) says authentication and authorization "audit information is logged under the `auth_audit`"
debug class (in JSON (JavaScript Object Notation) under `auth_json_audit`), at level 2 for a failure, 3 for
a success, 4 for authorization success, 5 for anonymous ones: "a higher log level includes logging of
events from lower levels" (Samba wiki, Setting up Audit Logging).

</details>

Samba's lines start with `Auth: [`, then the service and method, such as `LDAP,simple bind`, the user,
the time, the status, and `remote host [...]`, the address that asked (Samba source, `auth/auth_log.c`).

```show
title: "bob signs in to app1: who asks dc1"
text: "Step through one web sign-in and the records it leaves at idp and dc1."
simplifies: "app1's redirects and the token exchange are left out. Labels describe each record, not the exact line; Keycloak's lookup bind as svc-keycloak is one message."
scene:
  type: ladder
  from: "configs ws1.sh, idp.sh; Samba auth_log.c; dc1 and idp lines in capture 20261224-040805"
  parties: [{ws1: "ws1 (bob)"}, {idp: "idp (Keycloak)"}, {dc1: "dc1 (Samba AD)"}, {log1: "log1 (rsyslog)"}]
simulate:
  - caption: "bob's browser, sent by app1, posts his user name and password to Keycloak's sign-in form."
    send: [{from: ws1, to: idp, label: "sign-in form: bob, password"}]
  - caption: "Keycloak, bound to dc1 as its service account svc-keycloak, searches OU=Staff for bob."
    send: [{from: idp, to: dc1, label: "search for bob, as svc-keycloak"}]
  - caption: "To check the password, Keycloak binds again, as bob. dc1 is the one that decides."
    send: [{from: idp, to: dc1, label: "bind as bob (his password)"}]
  - caption: "dc1 records both binds. The remote host is idp's address: dc1 never sees ws1."
    send: [{from: dc1, to: log1, label: "Auth: LDAP simple bind, from idp"}]
    mark: {dc1: {text: remote host = idp, tone: info}}
  - caption: "Keycloak records its own event for the sign-in, with the client and the address the request came from."
    send: [{from: idp, to: log1, label: "LOGIN bob, client app1"}]
  - caption: "Outcome: dc1 knows a password was checked and by which service; Keycloak knows who wanted to reach which app. The two records together tell the story."
```

**Predict.** After Task 2, how many different remote host addresses do you expect on the `LDAP` lines of
`dc1.log`? Count the services in the office that bind as a person.

**Task 2.** On `dc1`, turn on the authentication audit at level 3, send it to syslog too, and forward all
of `dc1`'s syslog to `log1` over TCP:

```bash on:dc1
sed -i '/^\[global\]/a\	logging = syslog@3 file' /etc/samba/smb.conf
sed -i '/^\[global\]/a\	log level = 1 auth_audit:3' /etc/samba/smb.conf
testparm -s 2>/dev/null | grep -E 'log level|logging'
systemctl restart samba-ad-dc
echo '*.* @@log1.ad.harbor.test:514' > /etc/rsyslog.d/90-office.conf
systemctl enable rsyslog; systemctl restart rsyslog
```

- `sed -i '/^\[global\]/a\ …'`: add the line right after `[global]`. Run it once only.
- `log level = 1 auth_audit:3`: level 1 for everything, 3 for `auth_audit` (smb.conf(5)).
- `logging = syslog@3 file`: up to level 3 to syslog, everything to Samba's files (smb.conf(5)).
- `testparm -s`: print the configuration as Samba reads it (testparm(1)).
- `*.* @@log1…`: every facility and severity, to `log1` over TCP (rsyslog.conf(5)).

### What happened

```bash on:log1
grep -h "Auth: \[" /var/log/office/dc1.log | tail -6
```

Look for `Auth: [LDAP,simple bind` lines, each with a `status [...]` and a `remote host [ipv4:…]`. In
this lab's capture (lines cut with `…`):

```text
2026-12-24T14:08:22+00:00 dc1 samba[864]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=svc-keycloak,OU=Services,…] … status [NT_STATUS_OK] workstation [DC1] remote host [ipv4:10.60.0.10:47168] became [HARBOR]\[svc-keycloak] … local host [ipv4:10.60.0.11:636]
2026-12-24T14:08:22+00:00 dc1 samba[862]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=Dave Harbor,OU=Staff,…] … status [NT_STATUS_WRONG_PASSWORD] workstation [DC1] remote host [ipv4:10.60.0.10:47172] mapped to [HARBOR]\[dave]. local host [ipv4:10.60.0.11:636]
2026-12-24T14:08:23+00:00 dc1 samba[864]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=Carol Harbor,OU=Staff,…] … status [NT_STATUS_OK] workstation [DC1] remote host [ipv4:10.60.0.41:38050] became [HARBOR]\[carol] … local host [ipv4:10.60.0.11:636]
2026-12-24T14:08:23+00:00 dc1 samba[864]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=svc-tacacs,OU=Services,…] … status [NT_STATUS_OK] workstation [DC1] remote host [ipv4:10.60.0.42:37930] became [HARBOR]\[svc-tacacs] … local host [ipv4:10.60.0.11:636]
2026-12-24T14:08:23+00:00 dc1 samba[864]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=Bob Harbor,OU=Staff,…] … status [NT_STATUS_OK] workstation [DC1] remote host [ipv4:10.60.0.42:37930] became [HARBOR]\[bob] … local host [ipv4:10.60.0.11:636]
2026-12-24T14:08:23+00:00 dc1 samba[864]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=svc-tacacs,OU=Services,…] … status [NT_STATUS_OK] workstation [DC1] remote host [ipv4:10.60.0.42:37930] became [HARBOR]\[svc-tacacs] … local host [ipv4:10.60.0.11:636]
```

<details class="deeper"><summary>Going deeper: reading the bind lines, and carol's Kerberos line</summary>

Every bind is `simple bind/TLS`, to LDAPS port 636, from three remote hosts: Keycloak (10.60.0.10),
`radius1` (.41) and `tacacs1` (.42). Each service binds as its own account to search, and as the person
to check a password. A wrong password shows `status [NT_STATUS_WRONG_PASSWORD]` and `mapped to` instead
of `became`: the account the DC matched, but didn't sign in.

carol's `kinit` on `ws1` leaves a Kerberos line instead:

```bash on:log1
grep -h "Kerberos KDC" /var/log/office/dc1.log | tail -1
```

```text
2026-12-24T14:08:59+00:00 dc1 samba[819]:   Auth: [Kerberos KDC,ENC-TS Pre-authentication] user [(null)]\[carol@AD.HARBOR.TEST] at [Thu, 24 Dec 2026 14:08:59.906118 UTC] with [aes256-cts-hmac-sha1-96] status [NT_STATUS_OK] workstation [(null)] remote host [ipv4:10.60.0.31:51364] became [HARBOR]\[carol] … local host [NULL]
```

Here the remote host is `ws1`, 10.60.0.31: carol's own machine asks the KDC directly.

```bash on:log1
grep 'LDAP,simple bind' /var/log/office/dc1.log | grep -o 'remote host \[ipv4:[0-9.]*' | sort | uniq -c
```

`grep -o` prints only the address; `sort | uniq -c` counts each. Look for the three addresses above,
`ipv4:10.60.0.10`, `.41` and `.42`, one per service that binds as a person: `dc1` sees each password
check from the service that asked, not the person. For who, from where and for which app, you need the
service's own log too.

</details>

```quiz
question: "A failed LDAP bind on dc1 shows remote host 10.60.0.41. What does that tell you?"
choices:
  - text: "radius1 checked someone's password and it was wrong; the person was on the Wi-Fi, somewhere else"
    correct: true
    why: "10.60.0.41 is radius1, which binds as the person for each Wi-Fi request. The person's device is in radius1's records, not dc1's."
  - text: "Someone at 10.60.0.41 is guessing passwords against dc1 directly"
    why: "Every service that checks passwords by a bind shows up as the remote host. The address is the service, not the person."
  - text: "Nothing: remote host is dc1's own address"
    why: "Samba logs the local host separately; remote host is the side that asked."
```

## Part 3 — A Linux server and the router

### The idea

Two more machines hold records `dc1` never sees. On `srv1`, carol logs in with a ticket `srv1` checks
alone. `sshd` writes one line per decision: `Accepted` or `Failed`, the method, the user and the address
(OpenSSH source, `auth.c`); a ticket login shows `gssapi-with-mic`. `sshd` logs under facility `AUTH` by
default (sshd_config(5), `SyslogFacility`), while the Pluggable Authentication Modules (PAM) and SSSD's
PAM module write under `authpriv`; `auth,authpriv.*` takes both.

<details class="deeper"><summary>Going deeper: the TACACS+ accounting record, and imfile</summary>

On `r1`, bob's commands go to `tacacs1` as accounting records: RFC 8907 §8.3 has the client send one
"for every command entered" when command accounting is configured, as on `r1`
(`accounting event command record start-stop`). tac_plus-ng writes one record a line: a timestamp, the
network access server (NAS) address, the user, the port, the client address, the record type, then the
command (tac_plus-ng documentation, 4.5.1 Accounting). It's a file, so rsyslog's `imfile` reads it: "the
file is read line-by-line and any line read is passed to rsyslog's rule engine", resuming where it
stopped after a restart.

Why TACACS+ can account for each command at all: RFC 8907 calls the separation of authentication,
authorization and accounting "a key element" of its design, and says the separation is useful specifically
for the authorization and accounting of individual commands in a session ([RFC 8907
§1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1)). The RFC, from September 2020, clarifies the
subset of TACACS+ that device-administration implementations share; until then the protocol was defined only
by a draft that was never standardized.

</details>

```show
title: "Records that dc1 never sees"
text: "Step through carol's SSH login to srv1 and bob's change on r1, and how each record reaches log1."
simplifies: "The TACACS+ authentication and authorization messages and the bind at dc1 for bob's login are left out; START and STOP are one message."
scene:
  type: ladder
  from: "configs srv1, tacacs1, r1; tac_plus-ng 4.5.1; srv1 + tacacs-acct lines: capture 20261224-040805"
  parties: [{ws1: "ws1"}, {dc1: "dc1 (KDC)"}, {srv1: "srv1 (sshd)"}, {r1: "r1 (SR Linux)"}, {tacacs1: "tacacs1"}, {log1: "log1"}]
simulate:
  - caption: "carol gets a service ticket for srv1 from the KDC. dc1 records her sign-in, but not what she does next."
    send: [{from: ws1, to: dc1, label: "ticket request, carol"}, {from: dc1, to: ws1, label: "ticket for srv1"}]
  - caption: "She logs in to srv1 with the ticket. sshd checks it with srv1's own key and writes an Accepted line."
    send: [{from: ws1, to: srv1, label: "SSH, GSSAPI with the ticket"}]
    mark: {srv1: {text: Accepted gssapi, tone: ok}}
  - caption: "srv1's rsyslog forwards its auth and authpriv messages to log1 over TCP."
    send: [{from: srv1, to: log1, label: "sshd: Accepted … for carol"}]
  - caption: "bob, logged in to r1 through TACACS+, sets a new description on ethernet-1/1. r1 sends an accounting record for the command."
    send: [{from: ws1, to: r1, label: "set / interface ethernet-1/1 …"}, {from: r1, to: tacacs1, label: "accounting: bob, the command"}]
  - caption: "tac_plus-ng appends one line to acct.log. rsyslog's imfile reads the new line, tags it and forwards it."
    send: [{from: tacacs1, to: log1, label: "tacacs-acct: 10.60.0.1 bob … cmd"}]
    mark: {tacacs1: {text: acct.log, tone: info}}
  - caption: "Outcome: srv1 and tacacs1 hold facts no other machine knows: a ticket login checked locally, and the exact command typed."
```

**Predict.** If you forward only `authpriv.*` from `srv1`, will `sshd`'s `Accepted` lines reach `log1`?

**Task 3.** On `srv1`, see which facility `sshd` uses, then forward the authentication messages to `log1`
over TCP:

```bash on:srv1
grep -rhi '^SyslogFacility' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/
echo 'auth,authpriv.* @@log1.ad.harbor.test:514' > /etc/rsyslog.d/90-office.conf
systemctl enable rsyslog; systemctl restart rsyslog
```

- `grep -rhi '^SyslogFacility' …`: no answer means the default, `AUTH`.
- `auth,authpriv.*`: both facilities, every severity (rsyslog.conf(5): facility, a dot, severity).

**Task 4.** On `tacacs1`, read tac_plus-ng's accounting and access files line by line, and forward them
to `log1` over TCP:

```bash on:tacacs1
cat > /etc/rsyslog.d/50-tacacs.conf <<'CONF'
module(load="imfile")
input(type="imfile" File="/var/log/tac_plus-ng/acct.log" Tag="tacacs-acct:" Facility="local6" Severity="info")
input(type="imfile" File="/var/log/tac_plus-ng/access.log" Tag="tacacs-access:" Facility="local6" Severity="info")
local6.* @@log1.ad.harbor.test:514
CONF
rsyslogd -N1
systemctl enable rsyslog; systemctl restart rsyslog
```

- `File=`: the file to follow: `acct.log` the accounting records, `access.log` the logins (the `log`
  destinations in `/etc/tac_plus-ng/tac_plus-ng.cfg`).
- `Tag=`: each line's tag, "include a colon if desired", to find these lines on `log1`.
- `Facility="local6"`: a facility left for local use, so `local6.*` forwards exactly these.

### What happened

```bash on:log1
grep -h sshd /var/log/office/srv1.log | tail -6
```

Look for `Accepted gssapi-with-mic for carol@ad.harbor.test` from `ws1`, 10.60.0.31. In this lab's
capture:

```text
2026-12-24T14:09:39+00:00 srv1 sshd-session[3054]: Accepted gssapi-with-mic for carol@ad.harbor.test from 10.60.0.31 port 32834 ssh2: carol@AD.HARBOR.TEST
2026-12-24T14:09:39+00:00 srv1 sshd-session[3054]: pam_unix(sshd:session): session opened for user carol@ad.harbor.test(uid=485401110) by carol@ad.harbor.test(uid=0)
2026-12-24T14:09:40+00:00 srv1 sshd-session[3054]: pam_env(sshd:session): Unable to open env file: /etc/default/locale
2026-12-24T14:09:40+00:00 srv1 sshd-session[3090]: Received disconnect from 10.60.0.31 port 32834:11: disconnected by user
2026-12-24T14:09:40+00:00 srv1 sshd-session[3090]: Disconnected from user carol@ad.harbor.test 10.60.0.31 port 32834
2026-12-24T14:09:40+00:00 srv1 sshd-session[3054]: pam_unix(sshd:session): session closed for user carol@ad.harbor.test
```

<details class="deeper"><summary>Going deeper: sshd-session, the #011 in the lines, and the facility</summary>

Since OpenSSH 9.8, `sshd` hands each connection to a separate `sshd-session` program (OpenSSH 9.8
release notes), which also writes the PAM session lines here; `grep sshd` finds them all.

```bash on:log1
tail -6 /var/log/office/tacacs1.log
```

Look for `r1`'s address 10.60.0.1, `bob`, `start` or `stop`, and his command. `tacacs-access:` lines
are logins from `access.log`:

```text
2026-12-24T14:09:06+00:00 tacacs1 tacacs-acct: 2026-12-24 14:09:06 +0000 10.60.0.1#011bob#011ssh#01110.60.0.31#011start#011shell#011show interface ethernet-1/1 brief
2026-12-24T14:09:06+00:00 tacacs1 tacacs-acct: 2026-12-24 14:09:06 +0000 10.60.0.1#011bob#011ssh#01110.60.0.31#011stop#011shell#011show interface ethernet-1/1 brief
2026-12-24T14:09:41+00:00 tacacs1 tacacs-access: 2026-12-24 14:09:41 +0000 10.60.0.1#011bob#011ssh#01110.60.0.31#011shell login succeeded
2026-12-24T14:09:44+00:00 tacacs1 tacacs-acct: 2026-12-24 14:09:44 +0000 10.60.0.1#011bob#011ssh#01110.60.0.31#011start#011shell#011show interface ethernet-1/1 brief
2026-12-24T14:09:44+00:00 tacacs1 tacacs-acct: 2026-12-24 14:09:44 +0000 10.60.0.1#011bob#011ssh#01110.60.0.31#011stop#011shell#011show interface ethernet-1/1 brief
2026-12-24T14:10:20+00:00 tacacs1 tacacs-access: 2026-12-24 14:10:20 +0000 10.60.0.1#011bob#011ssh#01110.60.0.31#011shell login succeeded
```

tac_plus-ng separates fields with tabs, and rsyslog replaces control characters it receives with a prefix
and a three-digit octal number (`$EscapeControlCharactersOnReceive`, on by default; rsyslog docs), so
each tab (octal 011) shows as `#011`.

The answer to the prediction is no: `sshd` doesn't use `authpriv` unless told to. A rule for the wrong
facility sends nothing and gives no error.

tac_plus-ng's manual warns its logs "can hold user names, device addresses and commands": protect them
on `log1` too.

</details>

```quiz
question: "carol logged in to srv1 with a Kerberos ticket. Which record shows that she reached srv1?"
choices:
  - text: "sshd's Accepted line from srv1"
    correct: true
    why: "srv1 checks the ticket with its own key; only srv1 knows the login happened."
  - text: "The Kerberos sign-in on dc1"
    why: "That shows a ticket was issued, not that it was used, or when."
  - text: "An LDAP bind on dc1 from srv1"
    why: "With a ticket there is no password to check, so there is no bind as carol."
```

## Part 4 — Keycloak's events

### The idea

Keycloak records two kinds of events. **User events** are what people do: a `LOGIN`, a `LOGIN_ERROR`,
a logout. **Admin events** are changes administrators make, in the admin console or with `kcadm.sh`.
The `jboss-logging` event listener writes each event to Keycloak's server log, which this lab's `idp`
already sends to `log1`: its `KC_LOG` settings name `syslog`, the endpoint `10.60.0.50:514` and the
protocol `udp` (Keycloak's default is TCP; Keycloak, Configuring logging).

<details class="deeper"><summary>Going deeper: the listener's levels and fields</summary>

Two defaults matter. The listener logs success events at `debug` and errors at `warn` (Keycloak, All
provider configuration), below the server log's `info`, so this lab's `idp` raises the success level to
`info`. And admin events start off in the realm. Each event line has fields like `type`, `realmName`,
`clientId`, `userId`, `ipAddress`, and `error` for a failure, followed by the event's details (Keycloak
source, `JBossLoggingEventListenerProvider`).

</details>

```show
title: "Keycloak's audit switches, and one event line"
text: "Step through what Keycloak logs before and after Task 5, and the fields of one logged event."
simplifies: "Only the settings this lab touches; the field list is from Keycloak's source, without the session fields."
scene:
  type: table
  from: "iam-ops.clab.yml idp env; Keycloak all-provider config; JBossLoggingEventListenerProvider"
tables:
  "idp: logging and realm harbor":
    columns: [setting, value]
    rows:
      - [log handler, "syslog, UDP to log1"]
      - [success events at, "info (lab)"]
      - [error events at, "warn (default)"]
      - [admin events, "off"]
      - [admin event details, "off"]
  "one event line":
    columns: [field, says]
    rows:
      - [type, "LOGIN or LOGIN_ERROR"]
      - [clientId, "the app, e.g. app1"]
      - [userId, "the user's id, if known"]
      - [ipAddress, "where the request came from"]
      - [error, "why it failed"]
simulate:
  - caption: "Keycloak already sends its log to log1 over UDP. Since Task 1, log1 files it as idp.log."
    mark: {"idp: logging and realm harbor": {log handler: ok}}
  - caption: "Successful sign-ins are logged at info here; at the default debug they wouldn't appear in the server log at all."
    mark: {"idp: logging and realm harbor": {success events at: info}}
  - caption: "Each event becomes one line of key=value fields. A failure adds error, the reason."
    mark: {"one event line": {type: info, error: bad}}
  - caption: "Task 5 turns admin events on for realm harbor, with details, so Keycloak records changes to the realm too."
    tables: {"idp: logging and realm harbor": {set: [[admin events, "on"], [admin event details, "on"]]}}
    mark: {"idp: logging and realm harbor": {admin events: ok, admin event details: ok}}
  - caption: "Outcome: each sign-in and each failure leaves a line on log1, with who, where, and the result; admin events are on for the realm."
```

**Predict.** After Task 5, you change something in the realm with `kcadm.sh`. Will the admin event the
`jboss-logging` listener writes show the new value, or only which object changed?

**Task 5.** On `idp`, turn on admin events and their details for realm `harbor`, and read the settings
back:

```bash on:idp
kcadm.sh update realms/harbor -s adminEventsEnabled=true -s adminEventsDetailsEnabled=true
kcadm.sh get realms/harbor --fields eventsListeners,adminEventsEnabled,adminEventsDetailsEnabled
```

- `kcadm.sh update realms/harbor -s KEY=VALUE`: change attributes of the realm (Keycloak Server
  Administration Guide, the admin command line). `kcadm.sh` on `idp` is already signed in to the master realm.
- `adminEventsEnabled`: record admin events. `adminEventsDetailsEnabled`: include the representation, the
  JSON of what was sent with the change.
- `--fields LIST`: print only those attributes. `eventsListeners` should list `jboss-logging`.

**In the browser.** [Open the Keycloak admin console](web:idp:8080) as `admin` (`Admin-Lab-2026`, a
lab-only test value), choose realm `harbor`, and find the admin events settings among the realm
settings' events. The `kcadm.sh` lines above do the same work.

### What happened

```bash on:log1
grep -h 'type="LOGIN_ERROR"' /var/log/office/idp.log | tail -2
```

Look for the `clientId`, the `error` and the `username` typed; none if your office's failing script uses
the Wi-Fi. An earlier capture (ids and lines cut):

```text
2026-12-24T14:10:19.358+00:00 idp keycloak[1061] 2026-12-24 14:10:19,358 WARN  [org.keycloak.events] (executor-thread-4) type="LOGIN_ERROR", realmId="58282790…", realmName="harbor", clientId="app1", userId="8f4c889a…", ipAddress="10.60.0.31", error="invalid_user_credentials", auth_method="openid-connect", … username="dave"
2026-12-24T14:10:57.931+00:00 idp keycloak[1061] 2026-12-24 14:10:57,931 WARN  [org.keycloak.events] (executor-thread-4) type="LOGIN_ERROR", realmId="58282790…", realmName="harbor", clientId="app1", userId="8f4c889a…", ipAddress="10.60.0.31", error="invalid_user_credentials", auth_method="openid-connect", … username="dave"
```

<details class="deeper"><summary>Going deeper: the log levels, and what an admin event holds</summary>

Failures are logged at `WARN`, the listener's default error level.

```bash on:log1
grep -h 'type="LOGIN"' /var/log/office/idp.log | tail -2
```

Look for a successful sign-in with `clientId="app1"` and a `userId`: bob's, from `office-day`.

```text
2026-12-24T14:10:16.654+00:00 idp keycloak[1061] 2026-12-24 14:10:16,654 INFO  [org.keycloak.events] (executor-thread-4) type="LOGIN", realmId="58282790…", realmName="harbor", clientId="app1", userId="7ee0680f…", sessionId="3TV0mxJn…", ipAddress="10.60.0.31", auth_method="openid-connect", … username="bob", …
2026-12-24T14:10:54.843+00:00 idp keycloak[1061] 2026-12-24 14:10:54,843 INFO  [org.keycloak.events] (executor-thread-4) type="LOGIN", realmId="58282790…", realmName="harbor", clientId="app1", userId="7ee0680f…", sessionId="AHUvDcpd…", ipAddress="10.60.0.31", auth_method="openid-connect", … username="bob", …
```

Successes are at `INFO`, as this lab sets. Both carry `ipAddress="10.60.0.31"`: `ws1`, where the browser
runs, an address `dc1`'s records never show.

The answer to the prediction, from Keycloak's documentation: only which object changed. The listener adds
the representation only when its own `include-representation` option is on too, `false` by default
(Keycloak, All provider configuration). After Task 5, a `kcadm.sh update realms/harbor` left this line on
`log1` (ids as captured): an `UPDATE` of a `REALM`, by the master realm's admin from 127.0.0.1, and no new
value in it.

```text
2026-12-26T00:14:30.453+00:00 idp keycloak[397] 2026-12-26 00:14:30,453 INFO  [org.keycloak.events] (executor-thread-20) operationType="UPDATE", realmId="f1c04aac-4eb5-4429-a078-3959561dd969", realmName="master", clientId="56e0f974-d7f2-4311-8454-ba1e9e6e6c80", userId="4993fbd9-cf3f-4134-a2b9-6e0a8ece8380", ipAddress="127.0.0.1", resourceType="REALM", resourcePath="null"
```

</details>

```quiz
question: "Keycloak sends its log to log1 over UDP. log1 was down for ten minutes. What do you know about sign-ins in those ten minutes?"
choices:
  - text: "Nothing from log1: those events were lost, and only another copy, such as Keycloak's own stored events, could fill the gap"
    correct: true
    why: "UDP has no acknowledgment, so nothing was queued. That is one reason RFC 5424 recommends a TLS-based transport and why TCP is used for the other senders."
  - text: "Keycloak resent them when log1 came back"
    why: "A UDP sender doesn't know a message was lost."
  - text: "dc1's binds show every sign-in, so nothing is missing"
    why: "dc1 shows the password checks, from idp's address. The app, the person's address and the result at Keycloak are only in Keycloak's events."
```

## Part 5 — RADIUS: the Wi-Fi's sign-ins and sessions

### The idea

`radius1` checks every Wi-Fi password by a bind as the person, so `dc1` records each check, from
`radius1`'s address. What `dc1` can't record is the Wi-Fi side: which access point or controller asked,
for which device, and how long the session lasted. Two RADIUS records carry that:

- the **authentication result**: FreeRADIUS logs "all (accept and reject) authentication results" when
  `auth = yes` in its `log` section, which this lab's `radius1` already has (radiusd.conf). Its
  `destination` decides where: `files` (`/var/log/freeradius/radius.log`) or `syslog`.
- **accounting**: the controller sends an Accounting-Request with `Acct-Status-Type` Start when a session
  begins and Stop when it ends, with `Acct-Session-Id` and, in a Stop, `Acct-Session-Time` (RFC 2866
  §5.1, §5.5, §5.7). On `ws1`, `office-day` plays the controller for carol, with `radclient ... acct`.

RADIUS accounting began with dial-up (Background). The same Start and Stop records now describe a
Wi-Fi session.

<details class="deeper"><summary>Going deeper: linelog and syslog</summary>

FreeRADIUS's `linelog` module writes one line per request from a format; "If the filename is "syslog",
then the log messages will go to syslog" (FreeRADIUS 3.2, mods-available/linelog).

</details>

```show
title: "carol joins the Wi-Fi: three records, two machines"
text: "Step through one Wi-Fi session and the records radius1 and dc1 keep."
simplifies: "The controller is ws1 with radclient; PAP inside RADIUS, no EAP. Labels describe each record."
scene:
  type: ladder
  from: "configs ws1.sh (office-day), radius1.sh; RFC 2865, RFC 2866; iam-ops-audit Task 6"
  parties: [{ctl: "controller (ws1)"}, {radius1: "radius1"}, {dc1: "dc1"}, {log1: "log1"}]
simulate:
  - caption: "carol's device joins. The controller asks radius1 with an Access-Request."
    send: [{from: ctl, to: radius1, label: "Access-Request, carol"}]
  - caption: "radius1 binds as carol at dc1. dc1 records the bind, from radius1's address."
    send: [{from: radius1, to: dc1, label: "LDAP bind as carol"}, {from: dc1, to: log1, label: "Auth: bind, remote host radius1"}]
  - caption: "radius1 accepts, and logs the result: Login OK, with the user and the client that asked."
    send: [{from: radius1, to: ctl, label: "Access-Accept"}, {from: radius1, to: log1, label: "Login OK: [carol] (from client wifi)"}]
  - caption: "The controller reports the session: an Accounting Start, and later a Stop with how long it lasted."
    send: [{from: ctl, to: radius1, label: "Accounting-Request Start"}, {from: ctl, to: radius1, label: "Accounting-Request Stop, 25 s"}]
  - caption: "linelog writes one syslog line per record, and rsyslog sends it to log1. Only radius1 knew the session's length and the device."
    send: [{from: radius1, to: log1, label: "Accounting Start / Stop, carol"}]
    mark: {radius1: {text: "linelog to syslog", tone: ok}}
```

**Predict.** `dc1` records a bind for each of carol's Wi-Fi sign-ins. Does it record anything when her
Wi-Fi session ends?

**Task 6.** On `radius1`, send the authentication results to syslog, add a `linelog` module that writes
each accounting record to syslog, use it in the accounting section, and forward both to `log1`:

```bash on:radius1
R=/etc/freeradius/3.0
cat > $R/mods-enabled/acct_syslog <<'CONF'
linelog acct_syslog {
	filename = syslog
	syslog_facility = local5
	syslog_severity = info
	format = "Accounting %{Acct-Status-Type} user=%{User-Name} nas=%{NAS-Identifier} ip=%{NAS-IP-Address} session=%{Acct-Session-Id} station=%{Calling-Station-Id} time=%{%{Acct-Session-Time}:-0}"
}
CONF
sed -i -E '/^\taccounting \{/,/^\t\}/ s/^(\t\t)ok$/\1acct_syslog/' $R/sites-available/default
sed -i -E 's/^(\s*)destination = files/\1destination = syslog/' $R/radiusd.conf
freeradius -C && systemctl restart freeradius
echo 'daemon.*,local5.* @@log1.ad.harbor.test:514' > /etc/rsyslog.d/90-office.conf
systemctl enable rsyslog; systemctl restart rsyslog
```

- `linelog acct_syslog { … }`: a new instance of the module, named `acct_syslog`. `filename = syslog`
  sends its lines to syslog, with the facility and severity given; `format` is the line, `%{Attribute}`
  the request's values (FreeRADIUS 3.2 linelog). `%{%{Acct-Session-Time}:-0}` means 0 when the
  attribute is missing, as in a Start.
- The first `sed`: in the `accounting { … }` section of the virtual server, replace `ok`, which only
  answered, with `acct_syslog`.
- The second: the `log` section's `destination = files` becomes `syslog`, with FreeRADIUS's default
  facility `daemon` (radiusd.conf).
- `freeradius -C`: check the configuration and exit, before the restart.

### What happened

```bash on:log1
grep -h -E "Login OK|Login incorrect|Accounting" /var/log/office/radius1.log | tail -6
```

Look for `Login OK: [carol]` and a pair of `Accounting Start` and `Stop` lines with the same `session`.
In this lab's capture (a run where the failing script used the Wi-Fi; yours may use `app1`):

```text
2026-12-26T00:08:32+00:00 radius1 radiusd[498]: Accounting Start user=carol nas=harbor-wifi ip=10.60.0.31 session=6B2F0580 station=02-60-00-00-00-33 time=0
2026-12-26T00:08:32+00:00 radius1 radiusd[498]: Accounting Stop user=carol nas=harbor-wifi ip=10.60.0.31 session=6B2F0580 station=02-60-00-00-00-33 time=25
2026-12-26T00:09:04+00:00 radius1 radiusd[498]: (16) Login incorrect (ldap: Bind credentials incorrect: Invalid credentials): [mia] (from client wifi port 0)
2026-12-26T00:09:05+00:00 radius1 radiusd[498]: (17) Login OK: [carol] (from client wifi port 0)
```

The answer to the prediction: no. `dc1` records the bind at the start; the Stop, with `time=25`, exists
only on `radius1`.

```quiz
question: "carol's laptop was on the Wi-Fi for 25 seconds. Which record says so?"
choices:
  - text: "The Accounting Stop on radius1, with Acct-Session-Time"
    correct: true
    why: "Only the controller knows when the session ended; it tells radius1 in the Stop record (RFC 2866)."
  - text: "dc1's bind record"
    why: "The bind is the password check at the start; dc1 never hears about the end."
  - text: "The Login OK line"
    why: "That is the sign-in's result, at the start."
```

## Part 6 — Changes to the directory: who disabled alice?

### The idea

The trail so far records sign-ins. An investigation also asks about changes: who disabled this account,
who added that person to ops, and when. Samba audits changes to its directory under debug classes of their
own, at level 5 (smb.conf(5), `log level`); this is NIST SP 800-53 AC-2(4), automated audit of account
actions (`iam-primer`, Part 4).

<details class="deeper"><summary>Going deeper: the three change-audit classes</summary>

smb.conf(5): `dsdb_audit` for "Database modifications", `dsdb_password_audit` for "Successful password
changes and resets, and authentication related attribute changes", and `dsdb_group_audit` for group
membership.

</details>

```show
title: "A disable, and the record it leaves"
text: "Step through a disable sent from ws1, and the parts of dc1's change record."
simplifies: "One change, one record; the field names are described, not quoted. Your own run shows the real line."
scene:
  type: ladder
  from: "smb.conf(5) log level (dsdb_audit, dsdb_password_audit, dsdb_group_audit); iam-ops-audit Task 7"
  parties: [{ws1: "ws1 (office-probe)"}, {dc1: "dc1 (Samba AD)"}, {log1: "log1"}]
simulate:
  - caption: "office-probe on ws1 disables alice with samba-tool over LDAP, signed in as Administrator."
    send: [{from: ws1, to: dc1, label: "modify alice: userAccountControl 514"}]
  - caption: "dc1 applies the change and, with the audit classes at level 5, writes a record: who, from where, which object, which attribute."
    send: [{from: dc1, to: log1, label: "change record: alice, userAccountControl"}]
    mark: {dc1: {text: "dsdb audit", tone: ok}}
  - caption: "The record carries the time of the change: the answer to 'when', from dc1's own clock."
```

**Predict.** office-probe disables alice from `ws1`. Will `dc1`'s record name `ws1`'s address, and which
account will it say made the change?

**Task 7.** On `dc1`, add the three change-audit classes to Samba's log level and restart it; on `ws1`,
run a short `office-probe alice 20`, which disables alice at a time it prints; then on `log1`, find
`dc1`'s record of that change and write its time:

```bash on:dc1
sed -i -E 's/^([[:space:]]*log level = .*auth_audit:3)$/\1 dsdb_audit:5 dsdb_password_audit:5 dsdb_group_audit:5/' /etc/samba/smb.conf
sed -i -E 's/^([[:space:]]*logging = syslog)@3/\1@5/' /etc/samba/smb.conf
testparm -s 2>/dev/null | grep -E 'log level|logging'
systemctl restart samba-ad-dc
```

```bash on:ws1
office-probe alice 20
```

```bash on:log1
grep -hi "alice" /var/log/office/dc1.log | grep -i userAccountControl | tail -2
echo HH:MM:SS > /root/answers/alice-disabled
```

- The `sed`: add the classes after `auth_audit:3` on the `log level` line Task 2 made.
- `dsdb_audit:5 dsdb_password_audit:5 dsdb_group_audit:5`: level 5 of each class logs the changes
  (smb.conf(5)).
- The second `sed`: Task 2 sent syslog only messages up to level 3 (`syslog@3`); the changes are logged at
  level 5, so the limit goes to 5. The other classes stay at their own levels.
- Replace `HH:MM:SS` with the time of the record of the disable from your own run.

### What happened

Look for a `DSDB Change [Modify]` line with alice's distinguished name (DN) and `userAccountControl`. A
record for carol, whose sign-ins update `lastLogon`:

```text
2026-12-26T03:41:29+00:00 dc1 samba[1370]:   DSDB Change [Modify] at [Sat, 26 Dec 2026 03:41:29.290198 UTC] status [Success] remote host [Unknown] SID [S-1-5-18] DN [CN=Carol Harbor,OU=Staff,DC=ad,DC=harbor,DC=test] attributes [replace: lastLogon [134427300892893140] replace: logonCount [164]]
```

alice's enable and disable in this lab's capture, made over LDAP from `dc1` itself:

```text
2026-12-26T04:49:04+00:00 dc1 samba[1083]:   DSDB Change [Modify] at [Sat, 26 Dec 2026 04:49:04.553582 UTC] status [Success] remote host [ipv4:10.60.0.11:52776] SID [S-1-5-21-999879228-2029659565-951353215-500] DN [CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test] attributes [delete: userAccountControl [514] add: userAccountControl [512]]
2026-12-26T04:49:07+00:00 dc1 samba[1085]:   DSDB Change [Modify] at [Sat, 26 Dec 2026 04:49:07.222664 UTC] status [Success] remote host [ipv4:10.60.0.11:52784] SID [S-1-5-21-999879228-2029659565-951353215-500] DN [CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test] attributes [delete: userAccountControl [512] add: userAccountControl [514]]
```

The second line is the disable: 512 out, 514 in, at 04:49:07.

<details class="deeper"><summary>Going deeper: reading a change record</summary>

In your run the remote host is `ws1`'s. The security identifier (SID) is the account that made the change:
one ending in `-500` is the domain's built-in Administrator; `S-1-5-18` is the local system, and
`remote host [Unknown]` means the change didn't come over the network: the server updated carol's
`lastLogon` itself at her sign-in. A change made with `samba-tool` straight on the database file, without
`-H ldap://…`, isn't written by the server and leaves no record here; office-probe's disable goes over LDAP
from `ws1`.

</details>

```quiz
question: "dc1's change record for alice's disable shows remote host 10.60.0.31. What does that tell you, and what doesn't it?"
choices:
  - text: "The change came over the network from ws1; which person sat there is in ws1's own records, not dc1's"
    correct: true
    why: "As with binds, dc1 sees the machine and the account that signed in to make the change."
  - text: "alice disabled herself from ws1"
    why: "The record names the account that made the change, Administrator here, not the object changed."
  - text: "Nothing: changes are not tied to an address"
    why: "Samba's records carry the remote host, as its authentication records do."
```

## Part 7 — The investigation, from log1 alone

### The idea

Three questions came in this morning. Someone keeps failing to sign in: who, and through which service?
And bob changed something on `r1`: for which ticket? Each question has a best source, and one field in it
that holds the answer. Start with the source every password check passes through, then confirm in the
service's own records.

```show
title: "Three questions, three files"
text: "Step through the investigation: which file answers each question, and which field to read."
simplifies: "The answers are yours to find; the table shows only where to look. Your office's failing user, service and ticket were drawn when the lab started."
scene:
  type: table
  from: "iam-ops-audit lab.yaml Task 8; Samba auth_log.c; Keycloak event fields; tac_plus-ng 4.5.1"
tables:
  investigation:
    columns: [question, file on log1, read]
    rows:
      - [who keeps failing, dc1.log, "mapped to, on failed binds"]
      - [through which service, dc1.log, "remote host of those binds"]
      - [which ticket on r1, tacacs1.log, "the set command"]
simulate:
  - caption: "Every password check in the office ends at dc1. Its failed binds say which account was tried, after mapped to."
    mark: {investigation: {"who keeps failing": {file on log1: info}}}
  - caption: "The remote host of those binds is the service that checked the password. Confirm in that service's own file: idp.log or radius1.log."
    mark: {investigation: {"through which service": {file on log1: info}}}
  - caption: "The router change is only in tacacs1's accounting: the command, the user, and r1's address."
    mark: {investigation: {"which ticket on r1": {file on log1: info}}}
  - caption: "Outcome: three answers, each from the source that saw it, all read on one server."
```

**Predict.** The failed binds on `dc1` for the failing user come from one address. Is it the address of
the person's computer?

**Task 8.** On `log1`, find the answers and write each to a file in `/root/answers`:

```bash on:log1
grep 'LDAP,simple bind' /var/log/office/dc1.log | grep WRONG_PASSWORD | grep -v 'CN=svc-' | grep -o 'mapped to [^ ]*' | sort | uniq -c
grep 'LDAP,simple bind' /var/log/office/dc1.log | grep WRONG_PASSWORD | grep -v 'CN=svc-' | grep -o 'remote host \[ipv4:[0-9.]*' | sort | uniq -c
grep 'set / interface' /var/log/office/tacacs1.log | tail -1
```

- `grep WRONG_PASSWORD`: only the binds `dc1` refused for a wrong password; `grep -v 'CN=svc-'` leaves out
  the service accounts' own binds.
- `grep -o 'mapped to [^ ]*' | sort | uniq -c`: count the refusals per account.
- `grep -o 'remote host \[ipv4:[0-9.]*'`: the address that asked `dc1`, counted the same way.
- `grep 'set / interface'`: the configuration commands on interfaces, as `r1` reported them.

Then confirm the service's view. If the address was `idp`'s, Keycloak's `LOGIN_ERROR` events carry the
user name typed and the browser's address; if it was `radius1`'s, Part 5's `Login incorrect` lines carry
the Wi-Fi client:

```bash on:log1
grep -h 'type="LOGIN_ERROR"' /var/log/office/idp.log | grep -o 'username="[^"]*"' | sort | uniq -c
grep -h 'Login incorrect' /var/log/office/radius1.log | tail -2
```

Write what you found, replacing the capitals:

```bash on:log1
mkdir -p /root/answers
echo USER > /root/answers/failing-user
echo ADDRESS > /root/answers/ldap-from
echo NUMBER > /root/answers/r1-ticket
```

- `USER`: the account that keeps failing. `ADDRESS`: the IPv4 address in `remote host` of its failed
  binds. `NUMBER`: the ticket number in the description bob set on `ethernet-1/1`.

### What happened

In this lab's capture, the office drew a script failing over the Wi-Fi. Your office drew its own user,
service and ticket when the lab started, so your answers differ. Two of its failed binds (cut at
`local host`):

```text
2026-12-26T00:05:28+00:00 dc1 samba[1685]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=Mia Harbor,OU=Staff,DC=ad,DC=harbor,DC=test] at [Sat, 26 Dec 2026 00:05:28.893138 UTC] with [Plaintext] status [NT_STATUS_WRONG_PASSWORD] workstation [DC1] remote host [ipv4:10.60.0.41:52014] mapped to [HARBOR]\[mia].
2026-12-26T00:06:05+00:00 dc1 samba[1685]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=Mia Harbor,OU=Staff,DC=ad,DC=harbor,DC=test] at [Sat, 26 Dec 2026 00:06:05.751608 UTC] with [Plaintext] status [NT_STATUS_WRONG_PASSWORD] workstation [DC1] remote host [ipv4:10.60.0.41:52014] mapped to [HARBOR]\[mia].
```

10.60.0.41 is `radius1`, so the confirmation was in `radius1.log` (Part 5), and Keycloak's
`LOGIN_ERROR` search found nothing:

```text
2026-12-26T00:09:04+00:00 radius1 radiusd[498]: (16) Login incorrect (ldap: Bind credentials incorrect: Invalid credentials): [mia] (from client wifi port 0)
```

The answer to the prediction: no. The failed binds come from the service that checked the password. One
user, a steady rhythm, one service: that reads like a forgotten device or script with an old password,
not an attack across many accounts. Next, ask the account's owner.

> **Think about it:** the trail showed what happened, but only for what was logged. Which question from
> today could you not have answered if `log1` had been down this morning?

```quiz
question: "The failing user's binds on dc1 all show one service's address. What should the investigation conclude?"
choices:
  - text: "The failures come through that service; the person or device behind them is in that service's own records"
    correct: true
    why: "dc1 sees the service that checks the password. Keycloak's LOGIN_ERROR lines carry the browser's address; radius1's lines carry the Wi-Fi client."
  - text: "The service itself is trying to sign in as that user"
    why: "Keycloak and radius1 bind as the person only to check a password someone typed."
  - text: "Someone at that address is attacking dc1, so block it"
    why: "Blocking the service would stop every sign-in through it, and the source is behind it."
```

## Part 8 — Syslog over TLS

### The idea

Every sender so far uses UDP or plain TCP: anyone on the local area network (LAN) can read the records, and
over UDP lose them. RFC 5425 carries syslog over Transport Layer Security (TLS), on TCP port 6514 by default
("The TCP port 6514 has been allocated as the default port for syslog over TLS", §4.1), and RFC 5424 says
"All implementations of this specification MUST support a TLS-based transport" (§5.1).

<details class="deeper"><summary>Going deeper: rsyslog's TLS driver, and checking the peer</summary>

rsyslog does TLS through a network stream driver; `gtls` is the GnuTLS one. A driver name alone doesn't
encrypt: "set mode 1 to use TLS" (rsyslog omfwd docs). The sender should check whom it talks to:
`StreamDriverAuthMode="x509/name"` is "certificate validation and subject name authentication" (rsyslog
gtls driver docs). `log1` has a certificate from a small lab certificate authority (CA) made at lab start;
the CA's certificate is published over the Hypertext Transfer Protocol (HTTP) at `http://log1/ca.crt`.

</details>

```show
title: "dc1 to log1, plain and over TLS"
text: "Step through what an eavesdropper on the LAN sees before and after Task 9."
simplifies: "The TLS handshake is one message; log1 checks no client certificate (anon), dc1 checks log1's name."
scene:
  type: ladder
  from: "iam-ops-audit Task 9; RFC 5425; rsyslog omfwd, imtcp and gtls docs"
  parties: [{dc1: "dc1 (rsyslog)"}, {lan: "the LAN"}, {log1: "log1 (rsyslog)"}]
simulate:
  - caption: "Before: dc1 sends each record over TCP 514 in the clear. Anyone who can capture on the LAN reads user names and addresses."
    send: [{from: dc1, to: log1, label: "TCP 514: Auth: [LDAP,simple bind] …"}]
    mark: {lan: {text: "readable", tone: bad}}
  - caption: "After: dc1 opens TLS to log1 on port 6514 and checks that log1's certificate, signed by the lab CA, names log1.ad.harbor.test."
    send: [{from: dc1, to: log1, label: "TLS handshake, port 6514"}, {from: log1, to: dc1, label: "certificate: log1.ad.harbor.test"}]
  - caption: "Records now cross the LAN encrypted. A machine that pretended to be log1 without that certificate would be refused."
    send: [{from: dc1, to: log1, label: "TLS: records"}]
    mark: {lan: {text: "encrypted", tone: ok}}
```

**Predict.** After the change, `dc1`'s records still land in `/var/log/office/dc1.log`. Why doesn't
`log1`'s per-host file care which port they came in on?

**Task 9.** On `log1`, listen for syslog over TLS on port 6514 with its own certificate:

```bash on:log1
install -d -m 700 /etc/rsyslog.d/tls
install -m 600 /etc/pyite/ca/ca.crt /etc/pyite/ca/log1.ad.harbor.test.crt /etc/pyite/ca/log1.ad.harbor.test.key /etc/rsyslog.d/tls/
cat > /etc/rsyslog.d/20-office-tls.conf <<'CONF'
global(DefaultNetstreamDriverCAFile="/etc/rsyslog.d/tls/ca.crt"
       DefaultNetstreamDriverCertFile="/etc/rsyslog.d/tls/log1.ad.harbor.test.crt"
       DefaultNetstreamDriverKeyFile="/etc/rsyslog.d/tls/log1.ad.harbor.test.key")
input(type="imtcp" port="6514" StreamDriver.Name="gtls" StreamDriver.Mode="1" StreamDriver.AuthMode="anon")
CONF
rsyslogd -N1
systemctl restart rsyslog
ss -ltn | grep ':6514 '
```

Then on `dc1`, fetch the lab CA's certificate and send over TLS instead of plain TCP:

```bash on:dc1
mkdir -p /etc/rsyslog.d/tls; curl -fs -o /etc/rsyslog.d/tls/harbor-log-ca.crt http://log1.ad.harbor.test/ca.crt
cat > /etc/rsyslog.d/90-office.conf <<'CONF'
global(DefaultNetstreamDriverCAFile="/etc/rsyslog.d/tls/harbor-log-ca.crt")
*.* action(type="omfwd" target="log1.ad.harbor.test" port="6514" protocol="tcp"
           StreamDriver="gtls" StreamDriverMode="1" StreamDriverAuthMode="x509/name"
           StreamDriverPermittedPeers="log1.ad.harbor.test")
CONF
rsyslogd -N1
systemctl restart rsyslog
```

- `install -d -m 700 DIR`, `install -m 600 FILES DIR`: copies of the certificates and key, for root only
  (install(1)), in `/etc/rsyslog.d`: the host's AppArmor profile for `rsyslogd` also confines this
  container's, and lets it read there, not in `/etc/pyite/ca` (`Permission denied`).
- `global(DefaultNetstreamDriver…File=…)`: the CA to trust, and on `log1` its own certificate and key
  (rsyslog global()).
- `input(type="imtcp" port="6514" StreamDriver.Name="gtls" StreamDriver.Mode="1" …)`: a TCP input that
  speaks only TLS; `AuthMode="anon"` checks no client certificate (rsyslog imtcp).
- `action(type="omfwd" … StreamDriverAuthMode="x509/name" StreamDriverPermittedPeers=…)`: forward over
  TLS, and accept only a certificate the CA signed for that name (rsyslog omfwd).
- `curl -fs -o FILE URL`: fetch the CA's certificate; `-f` fails on an HTTP error (curl(1)). Fetching it
  over plain HTTP trusts the LAN once; a real office would hand it out another way.

### What happened

On `log1`, the open connections: `dc1`, 10.60.0.11, on 6514, the others on 514:

```text
Recv-Q Send-Q Local Address:Port Peer Address:Port 
0      0         10.60.0.50:514    10.60.0.41:50242
0      0         10.60.0.50:6514   10.60.0.11:45772
0      0         10.60.0.50:514    10.60.0.42:39392
0      0         10.60.0.50:514    10.60.0.22:32986
```

From `dc1`, `openssl s_client -connect log1.ad.harbor.test:6514 -CAfile … -verify_hostname
log1.ad.harbor.test` makes rsyslog's check by hand (trimmed):

```text
subject=O=PYITE lab, CN=log1.ad.harbor.test
issuer=O=PYITE lab, CN=Harbor log CA
    Verify return code: 0 (ok)
```

The answer to the prediction: `%HOSTNAME%` comes from the message, not the connection, so `dc1`'s lines
keep landing in `dc1.log`.

```quiz
question: "dc1's action has StreamDriverMode 1 but you forgot StreamDriverAuthMode x509/name and used anon. What is lost?"
choices:
  - text: "The records are still encrypted, but dc1 would send them to any machine that answers as log1"
    correct: true
    why: "anon encrypts without checking who the peer is; x509/name checks the certificate and its name."
  - text: "Nothing: TLS always checks the certificate"
    why: "The auth mode decides that; anon does not authenticate the peer."
  - text: "The records go in the clear"
    why: "Mode 1 is TLS; the auth mode only decides how the peer is checked."
```

## Implementation notes

- Samba writes `simple bind/TLS` for a bind over TLS (`auth_simple.c`); `LDAP,simple bind` matches both.
- Keycloak's syslog handler defaults to TCP; this lab sets UDP, so Task 1 needs `imudp` too.

## Summary

- One question needs pieces from several systems, so every record goes to one log server, which files it by
  the name of the host that sent it.
- The domain controller sees almost every password check, but from the address of the service that asked,
  not from the person's computer.
- Only the service's own log says who, from where and for which app. A ticket login on the Linux server and
  a command on the router never reach the domain controller at all.
- Keycloak records what people do and, once you turned it on, what administrators change in the realm.
- RADIUS accounting adds the end of a Wi-Fi session and its length, which the domain controller never hears
  about.
- Directory changes have audit classes of their own. You found the moment an account was disabled, the
  address the change came from and the account that made it.
- You answered an investigation from the log server alone: which account keeps failing, through which
  service, and which ticket a router change was for.
- UDP loses messages silently and plain TCP sends them in the clear. You moved one sender to TLS, which
  encrypts the records and checks the log server's name.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Audit trail | the records of who did what, when and where, kept away from the hosts they describe | One trail, kept away from the hosts |
| Syslog | the messages in which hosts send their log lines over the network to a log server | Syslog over the network, and one file per host |
| Facility | the label on a syslog message, such as auth or authpriv, that forwarding rules select on | Part 3 — A Linux server and the router |
| Authentication audit | Samba's record of each sign-in the domain controller checks | Part 2 — The domain controller's authentication audit |
| Remote host | in Samba's records, the address that asked: usually a service, not the person | Part 2 — The domain controller's authentication audit |
| TACACS+ accounting | records, a start and a stop, of every command typed on the router | Part 3 — A Linux server and the router |
| User event and admin event | Keycloak's records of what people do, and of what administrators change | Part 4 — Keycloak's events |
| RADIUS accounting | Start and Stop records that say when a network session began, ended and how long it lasted | Part 5 — RADIUS: the Wi-Fi's sign-ins and sessions |
| Change audit | Samba's record of a change to the directory: who, from where, which object, which attribute | Part 6 — Changes to the directory: who disabled alice? |
| Syslog over TLS | syslog on TCP port 6514, encrypted, with the receiver's certificate checked | Part 8 — Syslog over TLS |

## Verify

```bash
labctl check iam-ops-audit
```

## Security lens

- **Protect the trail.** **Threat:** someone who takes over a host deletes what it logged. **Defense:** a
  copy on `log1`, with access to `log1` kept to a few people (AU-9).
- **Know what you lose.** UDP drops messages silently; plain TCP sends them in the clear. RFC 5424
  recommends a TLS-based transport, as Part 8 sets up for `dc1`. **How you'd notice:** a gap in a
  sender's file on `log1`.
- **One clock.** Every host on one time source, timestamps in UTC or with an offset (AU-8).
- **Logs hold sensitive data:** user names, addresses, commands. Keep Keycloak's representation off
  unless you need it, and `log1`'s files readable only by investigators.
- **Review, don't only collect** (AU-6): a steady count of failed binds shows only if someone looks.

## Further consideration

1. Only `dc1` sends over TLS after Part 8. Which sender would you move next, and what does it need?
2. Keycloak can also store events in its database. What does a second copy give you when
   `log1` is down, and what does it cost?

## Background

**SP 800-92.** The guide was written by Karen Kent and Murugiah Souppaya of NIST and published in September
2006 ([NIST, SP 800-92](https://csrc.nist.gov/pubs/sp/800/92/final)).

**Syslog.** Eric Allman is credited as the original inventor and author of the syslog daemon and protocol,
which was developed on Berkeley Software Distribution (BSD) systems (RFC
[3164](https://www.rfc-editor.org/rfc/rfc3164.html), abstract and acknowledgements). BSD syslog was never
formally standardized; the Internet Engineering Task Force (IETF) documented what implementations did in RFC
3164 in August 2001 and standardized syslog in RFC 5424 in March 2009. RFC 5424's reason for a new design:
work on reliable and secure syslog lacked a transport-independent base ([RFC 5424
§1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1)).

**RADIUS accounting.** RFC 2866, by C. Rigney of Livingston in June 2000, starts from dial-up modem pools: a
link to the outside world that needs careful security, authorization and accounting, best done from a single
database of users ([RFC 2866 §1](https://www.rfc-editor.org/rfc/rfc2866.html#section-1)).

## Reference

- [NIST SP 800-92, Guide to Computer Security Log Management (csrc.nist.gov)](https://csrc.nist.gov/pubs/sp/800/92/final):
  log management infrastructure, log servers that receive copies, host clocks and timestamps (Concepts)
- [NIST SP 800-53 Rev. 5 (csrc.nist.gov)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AU-3,
  AU-6, AU-8, AU-9 (Concepts, Security lens)
- [RFC 5424 §6.2](https://www.rfc-editor.org/rfc/rfc5424.html): syslog TIMESTAMP and HOSTNAME, no delivery
  acknowledgment, TLS transport recommended (Concepts, Parts 1, 4, Security lens)
- [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426.html) and [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html):
  syslog over UDP and over TCP (Concepts, Part 1)
- [rsyslog.conf(5) (manpages.debian.org)](https://manpages.debian.org/trixie/rsyslog/rsyslog.conf.5.en.html):
  selectors, facilities, `@` UDP and `@@` TCP forwarding, UDP "extremely lossy" (Concepts, Parts 2, 3)
- [rsyslog omfile, dynaFile (docs.rsyslog.com)](https://docs.rsyslog.com/doc/reference/parameters/omfile-dynafile.html):
  one file name per message from a template (Concepts, Part 1)
- [rsyslog properties: hostname](https://docs.rsyslog.com/doc/reference/properties/message-hostname.html),
  [fromhost-ip](https://docs.rsyslog.com/doc/reference/properties/message-fromhost-ip.html),
  [timereported](https://docs.rsyslog.com/doc/reference/properties/message-timereported.html) (Concepts, Part 1)
- [rsyslog imfile (docs.rsyslog.com)](https://docs.rsyslog.com/doc/configuration/modules/imfile.html):
  line-by-line reading, `File`, `Tag`, `Facility`, `Severity`, state files, `freshStartTail` (Part 3)
- [rsyslog imudp](https://docs.rsyslog.com/doc/configuration/modules/imudp.html) and
  [imtcp](https://docs.rsyslog.com/doc/configuration/modules/imtcp.html) (Part 1)
- [smb.conf(5) (samba.org)](https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html): `log level`,
  the `auth_audit` class and its levels 2–5, `logging` backends, `dsdb_audit` (Part 2, Further consideration)
- [Samba wiki, Setting up Audit Logging (wiki.samba.org)](https://wiki.samba.org/index.php/Setting_up_Audit_Logging):
  higher levels include lower ones; successful and failed authentication (Part 2)
- [Samba source, auth/auth_log.c and source4/auth/ntlm/auth_simple.c (github.com/samba-team/samba)](https://github.com/samba-team/samba/blob/master/auth/auth_log.c):
  the `Auth: [...]` line, `remote host`, `simple bind` and `simple bind/TLS` (Parts 2, 5, Implementation notes)
- [testparm(1) (samba.org)](https://www.samba.org/samba/docs/current/man-html/testparm.1.html): `-s` (Part 2)
- [sshd_config(5) (OpenSSH source)](https://github.com/openssh/openssh-portable/blob/master/sshd_config.5):
  `SyslogFacility`, default `AUTH` (Part 3)
- [OpenSSH source, auth.c](https://github.com/openssh/openssh-portable/blob/master/auth.c): the
  `Accepted`/`Failed … for … from … port … ssh2` line (Part 3)
- [OpenSSH 9.8 release notes (openssh.org)](https://www.openssh.org/txt/release-9.8): `sshd` split
  into `sshd` and `sshd-session` (Part 3)
- [rsyslog $EscapeControlCharactersOnReceive (docs.rsyslog.com)](https://docs.rsyslog.com/doc/configuration/input_directives/rsconf1_escapecontrolcharactersonreceive.html):
  control characters replaced by a three-digit octal number on reception, on by default (Part 3)
- [RFC 8907 §8.3](https://www.rfc-editor.org/rfc/rfc8907.html): TACACS+ accounting for every command (Part 3)
- [tac_plus-ng documentation (github.com/MarcJHuber/event-driven-servers)](https://github.com/MarcJHuber/event-driven-servers/blob/master/doc/tac_plus-ng.txt):
  4.5.1 Accounting, the record's fields, log formats, logs can hold user names, addresses and commands (Part 3)
- [Keycloak, All provider configuration (keycloak.org)](https://www.keycloak.org/server/all-provider-config):
  `jboss-logging` success level `debug`, error level `warn`, `include-representation` `false` (Part 4)
- [Keycloak, Configuring logging (keycloak.org)](https://www.keycloak.org/server/logging): the syslog
  handler, endpoint, protocol (default `tcp`), app name (Part 4, Implementation notes)
- [Keycloak source, JBossLoggingEventListenerProvider (github.com/keycloak/keycloak)](https://github.com/keycloak/keycloak/blob/main/services/src/main/java/org/keycloak/events/log/JBossLoggingEventListenerProvider.java):
  the fields of a logged user event and admin event; representation only when both realm and listener ask (Part 4)
- [Keycloak Server Administration Guide (keycloak.org)](https://www.keycloak.org/docs/latest/server_admin/index.html):
  auditing user events and admin events, LDAP federation, the admin command line (Parts 2, 4)
- [time_namespaces(7) (man7.org)](https://man7.org/linux/man-pages/man7/time_namespaces.7.html):
  `CLOCK_REALTIME` isn't virtualized (Concepts)
- [rsyslogd(8)](https://manpages.debian.org/trixie/rsyslog/rsyslogd.8.en.html): `-N` (Part 1);
  [ss(8)](https://manpages.debian.org/trixie/iproute2/ss.8.en.html) (Part 1)
- [NIST, SP 800-92](https://csrc.nist.gov/pubs/sp/800/92/final): authors Karen Kent and Murugiah
  Souppaya, published September 2006 (Background)
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html): August 2001, informational; abstract: BSD origin and "the
  observed behavior"; acknowledgements: Eric Allman "the original inventor and author of the syslog daemon and
  protocol"
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html) header and §1: March 2009; BSD syslog never formally
  standardized, RFC 3164 "describing some implementations found in the field" (Appendix A.1: many
  implementations differ) (Background)
- [RFC 5424 §1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1) again: content separated from
  transport, and why (Concepts, Background)
- [RFC 8907 §1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1) again: the separation of authentication,
  authorization and accounting, "The Draft" never standardized (Part 3)
- [RFC 2866 §1](https://www.rfc-editor.org/rfc/rfc2866.html#section-1): author, date, modem pools and a single
  database of users (Part 5, Background)
