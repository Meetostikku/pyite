# Servers that use the directory: SSSD

## Introduction

**What this lab is about.** `ldap-primer` drew the map: one account per person, kept in a directory that systems read with the Lightweight Directory Access Protocol (LDAP), and
a Linux server that asks it through the System Security Services Daemon (SSSD). The labs so far built and
protected that directory. This lab is the server's side: SSSD on `srv1` and `srv2`, so that people sign
in with the directory's account and password.

**Where SSSD came from.** SSSD's feature page for Fedora 11, the release it was targeted at, lists Stephen Gallagher and Simo Sorce as
its owners ([Fedora Project, Features/SSSD](https://fedoraproject.org/wiki/Features/SSSD)). SSSD can trace
its origins to the FreeIPA project, where it was meant to be FreeIPA's primary client component, originally
codenamed "Bluebox", and later became a separate project. The problem it took on was a client side built
from separate components, whose end result and operational efficiency had not always been optimal: nss_ldap and pam_krb5 supported
neither caching nor offline mode, so nscd and pam_ccreds were needed as well.

For mobile users who roam
between networks with their laptops, SSSD keeps credentials in a local cache so that authentication works
without a connection. With SSSD, only a single socket from SSSD to the LDAP server is needed ([Myllynen,
LWN.net, 2011](https://lwn.net/Articles/457415/)).

**Where it's used today.** SSSD's documentation calls it the client component of FreeIPA, 389 Directory
Server, Microsoft Active Directory, OpenLDAP and other directory servers
([SSSD documentation, introduction](https://sssd.io/docs/introduction.html)).

**Where this lab fits.** This is the third of the six labs on Harbor's directory in the `id-ldap` module.
It follows `ldap-directory-protect`, whose Transport Layer Security (TLS) and service account it uses, and comes before
`ldap-directory-sudo`, where the same servers take their sudo rules from the directory.

## Before you start

- `ldap-directory-protect`: Transport Layer Security (TLS) on `ldap1`, the lab's certificate authority (CA), and the read-only account
  `cn=sssd,ou=services,dc=harbor,dc=test`. This lab starts with all of that in place.
- `users-reading-directory` Step 3: how Linux looks a user up through the Name Service Switch (NSS) and
  checks a password through Pluggable Authentication Modules (PAM).

## Scenario

Harbor's two servers, `srv1` and `srv2`, still have only their local accounts. alice, bob and the others
exist in the directory, and nowhere else. Today you connect both servers to it with the System Security
Services Daemon (SSSD), so that a person signs in with the one password the directory, which speaks the Lightweight Directory
Access Protocol (LDAP), holds. Then you
make sure only the operations team, `ops`, can sign in to `srv2`, and you find out what happens to logins
on `srv1` when the directory can't be reached.

| Node | Role today |
|---|---|
| `ldap1` | the directory, with StartTLS and LDAP over TLS (LDAPS), anonymous reads closed |
| `srv1` | a server every staff member may sign in to |
| `srv2` | a server for the `ops` group only |
| `ws1` | where people sign in from, with Secure Shell (SSH) |

**Lab credentials** (lab-local test values): each person `<Name>-2026`, and the service account
`cn=sssd,ou=services,dc=harbor,dc=test` / `Sssd-2026`.

> **What's real here.** SSSD 2.10.1, OpenSSH and PAM are Debian's own packages, configured as on any
> Debian server. Only the network is small: one switch for the local area network (LAN), and the names in `/etc/hosts`.

## Concepts for this lab

### Two questions, two paths

SSSD is one local daemon on each host that sits between the programs that ask about users and the
directory. It has a cache, so after a user has found their way in once, they can still sign in when the
servers are unreachable, provided password storage is enabled (SSSD documentation, introduction). It took the place of separate
components that supported neither caching nor offline mode by themselves (the Introduction).

Linux itself splits identity into two subsystems—NSS for "who is this user?" and PAM for "is this
password right and may they log in?"—so SSSD answers both questions along two separate paths:

| Question | Asked by | Through | SSSD asks the directory |
|---|---|---|---|
| Who is alice: her number, group, home, shell? | any program: `ls`, `id`, `sshd` | NSS: `passwd: files sss` in `/etc/nsswitch.conf` | a search, bound as `cn=sssd` |
| Is this alice's password? May she log in here? | programs that sign people in: `sshd`, `login`, `sudo` | PAM: `pam_sss.so` in `/etc/pam.d/common-*` | a bind **as alice**, with the password she typed |

The password check is a bind: SSSD never reads alice's hash, it lets `ldap1` check the password
([sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html), `auth_provider = ldap`). That is why the service account can't read `userPassword` and
doesn't need to.

### sssd.conf

SSSD reads `/etc/sssd/sssd.conf`, a file of `[sections]` and `name = value` lines ([sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)). It must belong to root and be
readable by root only, because it holds the service account's password; SSSD refuses a file others can
read.

Each setting below handles one piece of the pipeline—which local subsystems SSSD serves, how it
finds and trusts the directory, which least-privilege account it binds with, and whether it may cache
hashes for outages:

| Line | Section | Means |
|---|---|---|
| `services = nss, pam` | `[sssd]` | answer NSS and PAM |
| `domains = harbor` | `[sssd]` | one domain, named in the next section's header |
| `id_provider = ldap` | `[domain/harbor]` | users and groups come from LDAP |
| `auth_provider = ldap` | | passwords are checked by binding to LDAP |
| `ldap_uri = ldap://ldap1.harbor.test` | | the server; several, comma-separated, are tried in order |
| `ldap_search_base = dc=harbor,dc=test` | | where searches start |
| `ldap_id_use_start_tls = true` | | StartTLS on every connection, before any bind |
| `ldap_tls_reqcert = demand` | | check the certificate; refuse the server if it fails |
| `ldap_default_bind_dn`, `ldap_default_authtok` | | the service account's distinguished name (DN) and its password |
| `cache_credentials = true` | | keep a hash of passwords that worked, for when the directory can't be reached |

SSSD's default schema, `ldap_schema = rfc2307`, reads group members from `memberUid`, which is what
Harbor's groups use ([sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)).

### The cache

SSSD keeps every user and group it has looked up in a cache on disk, `/var/lib/sss/db`, and answers
repeated questions from it without asking the directory each time. With `cache_credentials`, it also
keeps a hash of each password that worked.

When no directory server answers, SSSD goes **offline** and
answers from the cache, and keeps probing the servers at growing intervals to return online
([sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html), `cache_credentials`, `offline_credentials_expiration`, offline_timeout). Known users
are still known, and a person who has signed in before can sign in again.

The trade-off is freshness:
while a server is offline, it cannot see password changes or disabled accounts in the directory until it
reconnects.

## Part 1 — A server that knows the directory's people

### The idea

Before anyone can log in, the server must know who they are: `sshd` looks the name up first, and refuses
a name it can't find. That is NSS's half, and SSSD's service account does it.

```show
title: "getent passwd alice on srv1"
text: "Step through one NSS lookup: from the program, through nsswitch.conf and SSSD, to a search on ldap1."
simplifies: "SSSD's NSS responder and its LDAP back end are separate processes; they are drawn as one."
scene:
  type: ladder
  from: "ldap-directory-sssd, SSSD 2.10.1 on srv1: getent passwd alice"
  parties: [{getent: "getent (srv1)"}, {sssd: "SSSD (srv1)"}, {ldap1: "ldap1 (slapd)"}]
simulate:
  - caption: "getent asks the C library for alice. nsswitch.conf says passwd: files sss, so /etc/passwd is read first; alice isn't there, so the library asks SSSD."
    send: [{from: getent, to: sssd, label: "who is alice?"}]
  - caption: "Nothing in SSSD's cache. It connects to ldap1, does StartTLS, and binds as the service account."
    send: [{from: sssd, to: ldap1, label: "StartTLS, bind cn=sssd"}, {from: ldap1, to: sssd, label: "success (0)"}]
  - caption: "It searches from dc=harbor,dc=test for a posixAccount whose uid is alice."
    send: [{from: sssd, to: ldap1, label: "search (uid=alice)",
            pdu: {proto: LDAP searchRequest, base: "dc=harbor,dc=test", scope: sub, filter: "(&(objectClass=posixAccount)(uid=alice))"}, tag: [filter]}]
  - caption: "ldap1 returns alice's entry: uidNumber, gidNumber, homeDirectory, loginShell. No userPassword: the service account may not read it."
    send: [{from: ldap1, to: sssd, label: "searchResEntry uid=alice"}]
    mark: {sssd: "cached"}
  - caption: "SSSD stores her in its cache and hands the C library the passwd line: alice:*:10001:20001:…"
    send: [{from: sssd, to: getent, label: "alice:*:10001:20001"}]
```

**Predict.** In the passwd line, where a local account has `x`, what will SSSD's line have instead, and
why?

**Task 1.** On `srv1`, trust the lab CA, write `sssd.conf`, start SSSD, and look up alice and bob's
groups:

```bash on:srv1
curl -s -o /usr/local/share/ca-certificates/harbor-lab-ca.crt http://ldap1.harbor.test/ca.crt
update-ca-certificates
cat > /etc/sssd/sssd.conf <<'CONF'
[sssd]
services = nss, pam
domains = harbor

[domain/harbor]
id_provider = ldap
auth_provider = ldap
ldap_uri = ldap://ldap1.harbor.test
ldap_search_base = dc=harbor,dc=test
ldap_id_use_start_tls = true
ldap_tls_reqcert = demand
ldap_default_bind_dn = cn=sssd,ou=services,dc=harbor,dc=test
ldap_default_authtok = Sssd-2026
cache_credentials = true
CONF
chmod 600 /etc/sssd/sssd.conf
systemctl enable --now sssd
grep -E '^(passwd|group):' /etc/nsswitch.conf
getent passwd alice
id bob
```

- `chmod 600` before starting: SSSD checks the file's owner and mode.
- `systemctl enable --now` starts SSSD now and at every boot.
- `/etc/nsswitch.conf` already lists `sss`: Debian's `libnss-sss` package adds it when it is installed.

### What happened

```text
Updating certificates in /etc/ssl/certs...
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.
Synchronizing state of sssd.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable sssd
Created symlink '/etc/systemd/system/multi-user.target.wants/sssd.service' → '/usr/lib/systemd/system/sssd.service'.
passwd:         files sss
group:          files sss
alice:*:10001:20001:Alice Ng:/home/alice:/bin/bash
uid=10002(bob) gid=20002(ops) groups=20002(ops)
```

alice exists on `srv1` now, though no local file has her. The password field is `*`: SSSD never gives
NSS a password, because checking it is PAM's job. `id bob` shows his group `ops`, found by a second
search, for the `posixGroup` entries whose `memberUid` is `bob`.

```quiz
question: "getent passwd alice works on srv1. Which identity did SSSD use to search ldap1?"
choices:
  - text: "alice's, with her password"
    why: "Nobody typed alice's password: getent only asks who she is. SSSD binds as alice only to check a password at login."
  - text: "cn=sssd,ou=services,dc=harbor,dc=test, the service account in sssd.conf"
    correct: true
    why: "ldap_default_bind_dn and ldap_default_authtok are what SSSD binds as for every lookup."
  - text: "Anonymous"
    why: "Anonymous reads were closed in ldap-directory-protect; an anonymous search would return nothing."
```

## Part 2 — Signing in with the directory's password

### The idea

Now PAM's half. When alice signs in over SSH, `sshd` hands her password to PAM, and `pam_sss` passes it
to SSSD, which binds to `ldap1` as alice with it. If the bind succeeds, the password is right. At her
first login she has no home folder yet; `pam_mkhomedir` makes one from `/etc/skel`.

On a Debian server of your own, `pam_mkhomedir` is installed but switched off: nobody gets a home folder
until an administrator runs `pam-auth-update --enable mkhomedir`, which adds the module to the session
stack in `/etc/pam.d/common-session` ([pam-auth-update(8)](https://manpages.debian.org/trixie/libpam-runtime/pam-auth-update.8.en.html), pam_mkhomedir(8)). The lab image ran that
command for you when it was built. `grep mkhomedir /etc/pam.d/common-session` on `srv1` shows the line it
added.

```show
title: "alice signs in to srv1"
text: "Step through ssh alice@srv1: sshd, PAM, SSSD and a bind on ldap1 as alice."
simplifies: "PAM's account and session steps are drawn as one message each."
scene:
  type: ladder
  from: "ldap-directory-sssd, OpenSSH, PAM and SSSD 2.10.1 on srv1: ssh alice@srv1 from ws1"
  parties: [{ws1: "ws1 (ssh)"}, {sshd: "sshd + PAM (srv1)"}, {sssd: "SSSD (srv1)"}, {ldap1: "ldap1"}]
simulate:
  - caption: "alice types her password into ssh on ws1; it travels inside the SSH connection, encrypted, to sshd on srv1."
    send: [{from: ws1, to: sshd, label: "user alice, password"}]
  - caption: "PAM's auth stack: pam_unix finds no local alice; pam_sss hands the name and password to SSSD."
    send: [{from: sshd, to: sssd, label: "pam_sss: authenticate alice"}]
  - caption: "SSSD opens a connection to ldap1, does StartTLS, and binds as uid=alice with the password she typed."
    send: [{from: sssd, to: ldap1, label: "StartTLS, bind uid=alice"}, {from: ldap1, to: sssd, label: "success (0)"}]
    mark: {sssd: "hash cached"}
  - caption: "The bind worked, so the password is right. SSSD keeps a hash of it (cache_credentials) and tells PAM yes; the account step allows her too."
    send: [{from: sssd, to: sshd, label: "PAM_SUCCESS"}]
  - caption: "PAM's session step: pam_mkhomedir finds no /home/alice and makes it. alice gets her shell."
    send: [{from: sshd, to: ws1, label: "shell as alice"}]
    mark: {sshd: "/home/alice created"}
```

**Predict.** `ldap1` keeps a log of every bind. Whose DN will it log for this login: `cn=sssd`, alice's,
or both?

**Task 2.** From `ws1`, sign in to `srv1` as alice with her directory password, `Alice-2026`, and look
around. Then, on `ldap1`, find the binds in slapd's log:

```bash on:ws1
ssh alice@srv1.harbor.test
```

```bash on:srv1
id
pwd
ls -la
exit
```

```bash on:ldap1
journalctl -u slapd --since '-5 min' | grep -E 'BIND dn=' | tail -5
```

- ssh asks whether to trust `srv1`'s host key the first time; answer `yes`.
- slapd logs each operation with the `stats` level, `olcLogLevel: stats`, which the lab set on `ldap1`.

### What happened

```text
uid=10001(alice) gid=20001(staff) groups=20001(staff)
/home/alice
total 20
drwx------ 2 alice staff 4096 Dec 23 22:56 .
drwxr-xr-x 1 root  root  4096 Dec 23 22:56 ..
-rw-r--r-- 1 alice staff  220 Dec 23 22:56 .bash_logout
-rw-r--r-- 1 alice staff 3526 Dec 23 22:56 .bashrc
-rw-r--r-- 1 alice staff  807 Dec 23 22:56 .profile
```

…and on `ldap1`:

```text
Dec 23 22:56:14 ldap1 slapd[499]: conn=1003 op=1 BIND dn="cn=admin,dc=harbor,dc=test" mech=SIMPLE bind_ssf=0 ssf=256
Dec 23 22:56:15 ldap1 slapd[499]: conn=1004 op=2 BIND dn="cn=sssd,ou=services,dc=harbor,dc=test" method=128
Dec 23 22:56:15 ldap1 slapd[499]: conn=1004 op=2 BIND dn="cn=sssd,ou=services,dc=harbor,dc=test" mech=SIMPLE bind_ssf=0 ssf=256
Dec 23 22:56:15 ldap1 slapd[499]: conn=1005 op=2 BIND dn="uid=alice,ou=people,dc=harbor,dc=test" method=128
Dec 23 22:56:15 ldap1 slapd[499]: conn=1005 op=2 BIND dn="uid=alice,ou=people,dc=harbor,dc=test" mech=SIMPLE bind_ssf=0 ssf=256
```

alice is `uid=10001` with her directory groups, and she is in `/home/alice`, made at this first login
with the files from `/etc/skel`. slapd's log shows both DNs: `cn=sssd` for the lookups, and
`uid=alice` for the password check.

slapd logs each bind twice: as it arrives (`method=128`, the tag of
a simple bind) and when it's done. `op=2` means the bind was the connection's third operation: slapd counts
them from `op=0`. On SSSD's connections, `op=0` is the StartTLS request and `op=1` a search of the
server's own entry, the one with an empty name, where SSSD reads what the server supports.

`ssf=256` is
the strength of the TLS around the bind. The admin bind
before them is from setting up the lab.

```quiz
question: "Who checked alice's password when she signed in to srv1?"
choices:
  - text: "SSSD, by comparing it with her userPassword hash, which it read from ldap1"
    why: "SSSD can't read userPassword: the access rules keep it from the service account."
  - text: "ldap1, when SSSD bound as alice with the password she typed"
    correct: true
    why: "auth_provider = ldap: a successful bind is the check."
  - text: "sshd, against /etc/shadow"
    why: "alice isn't in /etc/shadow: pam_unix found nothing, and pam_sss took over."
```

## Part 3 — Who may sign in where

### The idea

By now, every person in the directory may sign in to any server that uses it, which is rarely what an
office wants. Separating authentication (checking who you are against the directory) from authorization
(deciding whether you may use *this* host) lets one central directory serve servers with very different
sensitivity. SSSD's **access provider** answers PAM's account question, "may this person use this
server?", after the password is checked.

`access_provider = simple` with `simple_allow_groups = ops`
lets in members of `ops` only ([sssd-simple(5)](https://manpages.debian.org/trixie/sssd-common/sssd-simple.5.en.html)). The rule lives on the server, so `srv1` and `srv2` can
differ while reading the same directory.

```show
title: "bob and alice sign in to srv2"
text: "Step through the access check on srv2 for bob, in ops, and for alice, in staff."
simplifies: "Both passwords are right; the table shows only the account step."
scene:
  type: table
  from: "ldap-directory-sssd, SSSD 2.10.1 on srv2: access_provider = simple, simple_allow_groups = ops"
tables:
  "srv2 decides":
    columns: [user, password, groups, account step, result]
    rows: []
simulate:
  - caption: "bob's password is right. His groups, from the directory, include ops, which simple_allow_groups names: allowed."
    tables: {"srv2 decides": {set: [[bob, right, ops, allowed, signed in]]}}
    mark: {"srv2 decides": {bob: ok}}
  - caption: "alice's password is right too, so the bind on ldap1 succeeds. But her only group is staff: the account step says no."
    tables: {"srv2 decides": {set: [[alice, right, staff, denied, refused]]}}
    mark: {"srv2 decides": {alice: bad}}
  - caption: "Outcome: authentication (who you are) and access (what you may use) are separate steps. A right password is not a ticket into every server."
```

**Predict.** When alice is refused on `srv2`, will ssh tell her it was her password, or something else?

**Task 3.** On `srv2`, do what you did on `srv1`, with two more lines in the domain. Then sign in from
`ws1` as bob, and as alice (`-n` stops `ssh` reading the rest of the block):

```bash on:srv2
curl -s -o /usr/local/share/ca-certificates/harbor-lab-ca.crt http://ldap1.harbor.test/ca.crt
update-ca-certificates
cat > /etc/sssd/sssd.conf <<'CONF'
[sssd]
services = nss, pam
domains = harbor

[domain/harbor]
id_provider = ldap
auth_provider = ldap
ldap_uri = ldap://ldap1.harbor.test
ldap_search_base = dc=harbor,dc=test
ldap_id_use_start_tls = true
ldap_tls_reqcert = demand
ldap_default_bind_dn = cn=sssd,ou=services,dc=harbor,dc=test
ldap_default_authtok = Sssd-2026
cache_credentials = true
access_provider = simple
simple_allow_groups = ops
CONF
chmod 600 /etc/sssd/sssd.conf
systemctl enable --now sssd
```

```bash on:ws1
ssh -n bob@srv2.harbor.test id
ssh -n alice@srv2.harbor.test id
```

Then, on `srv2`, read why alice was refused:

```bash on:srv2
journalctl -u ssh --since '-5 min' | grep -i alice | tail -3
```

### What happened

The first `ssh` to `srv2` asks whether to trust its host key, as `srv1` did in Part 2: answer `yes`.
Your fingerprint differs; each server makes its own key. Then type bob's password, `Bob-2026`:

```text
The authenticity of host 'srv2.harbor.test (10.20.0.22)' can't be established.
ED25519 key fingerprint is SHA256:IenEhoapLfr0p7ZI10+bJTc3dt0qzBQQEzyL8TKtzrc.
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
Warning: Permanently added 'srv2.harbor.test' (ED25519) to the list of known hosts.
bob@srv2.harbor.test's password:
uid=10002(bob) gid=20002(ops) groups=20002(ops)
```

…and alice, with `Alice-2026`:

```text
alice@srv2.harbor.test's password:
Connection closed by 10.20.0.22 port 22
```

…and `srv2`'s log:

```text
Dec 25 06:47:56 srv2 sshd-session[1605]: pam_sss(sshd:account): Access denied for user alice: 6 (Permission denied)
Dec 25 06:47:56 srv2 sshd-session[1605]: Failed password for alice from 10.20.0.31 port 37804 ssh2
Dec 25 06:47:56 srv2 sshd-session[1605]: fatal: Access denied for user alice by PAM account configuration [preauth]
```

bob is in. alice typed the right password and was still refused, and all ssh could tell her was
`Connection closed`: sshd tells a client nothing about why. The server's log says it. `pam_sss` reports
that the **account** step denied her. sshd's own line says `Failed password`, though the password was
right, so read the `pam_sss` lines, not that one. Telling the two apart is the first thing to
check when someone can't sign in.

You can ask the same question without anyone typing a password. `sssctl user-checks` looks the user up
the way a login would and runs one PAM step for a service: `-s sshd` uses sshd's PAM stack, and
`-a acct` runs only the account step, the one that refused alice ([sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html)):

```bash on:srv2
sssctl user-checks alice -s sshd -a acct
sssctl user-checks bob -s sshd -a acct
```

```text
pam_acct_mgmt: Permission denied

PAM Environment:
 - no env -
user: alice
action: acct
service: sshd

SSSD nss user lookup result:
 - user name: alice
 - user id: 10001
 - group id: 20001
 - gecos: Alice Ng
 - home directory: /home/alice
 - shell: /bin/bash

SSSD InfoPipe user lookup result:
 - name: alice
 - uidNumber: 10001
 - gidNumber: 20001
 - gecos: Alice Ng
 - homeDirectory: /home/alice
 - loginShell: /bin/bash

testing pam_acct_mgmt
```

```text
pam_acct_mgmt: Success
```

- `pam_acct_mgmt: Permission denied` for alice and `Success` for bob: the account step's answer, with no
  password and no ssh. (For bob only the first line is shown; the rest is like alice's.)
- `sssctl` looks alice up twice before the test: through NSS, as `id` would, and through SSSD's InfoPipe
  responder, which the next commands use too. Both found the same alice.

`sssctl` can also tell you which domains SSSD serves and which directory server it is talking to.
`domain-list` and `domain-status` ask SSSD's InfoPipe responder, an extra SSSD service for programs
that speak D-Bus. `services` in `sssd.conf` doesn't list it (`nss, pam`); D-Bus starts it when it is
asked (`sssd-ifp.service`), so these work as they are ([sssd-ifp(5)](https://manpages.debian.org/trixie/sssd-dbus/sssd-ifp.5.en.html)):

```bash on:srv1
sssctl domain-list
sssctl domain-status harbor
```

```text
harbor
Online status: Online

Active servers:
LDAP: ldap1.harbor.test

Discovered LDAP servers:
- ldap1.harbor.test
```

- `domain-list` names each domain in `domains`: here one, `harbor`.
- `Online status: Online`: SSSD can reach a server, so it answers from the directory, not only from its
  cache. Part 4 takes `ldap1` away.
- `Active servers` is the server SSSD is connected to; `Discovered LDAP servers` is the list from
  `ldap_uri`. `--active-server`, `--servers` and `--online` print one of the three parts each.

```quiz
question: "alice's password is right, and she can sign in to srv1, but srv2 refuses her. Where is the rule that refuses her?"
choices:
  - text: "In ldap1's access rules"
    why: "ldap1 accepted her bind. The directory doesn't know which servers she may use here."
  - text: "In srv2's sssd.conf: access_provider = simple with simple_allow_groups = ops"
    correct: true
    why: "Access is decided on each server, from the groups the directory gives."
  - text: "In srv2's /etc/passwd"
    why: "alice isn't in srv2's local files; she comes from the directory."
```

## Part 4 — When the directory is down

### The idea

If every login asked `ldap1`, then `ldap1` being down would mean nobody can sign in to anything, the
administrator included. SSSD's cache is what keeps servers usable through a directory outage: it knows the
people it has looked up, and with `cache_credentials` it can check a password against the hash it kept at
the last successful login. Someone who has never signed in to this server has no such hash.

```show
title: "srv1 with ldap1 out of reach"
text: "Step through alice and bob signing in to srv1 while srv1 can't reach ldap1."
simplifies: "SSSD notices that ldap1 doesn't answer after a few seconds and goes offline; the table starts after that."
scene:
  type: table
  from: "ldap-directory-sssd, SSSD 2.10.1 on srv1 with ip route add prohibit 10.20.0.11/32"
tables:
  "srv1, offline":
    columns: [user, "signed in before?", cached hash, result]
    rows: []
simulate:
  - caption: "srv1 can't reach ldap1. SSSD marks the domain offline and answers from its cache."
  - caption: "alice signed in to srv1 in Part 2. SSSD has her entry and the hash of the password that worked then: her password checks out against it."
    tables: {"srv1, offline": {set: [[alice, "yes (Part 2)", "yes", signed in]]}}
    mark: {"srv1, offline": {alice: ok}}
  - caption: "bob has never signed in to srv1. SSSD may know who he is, from Part 1's lookup, but it has no password to compare with: refused."
    tables: {"srv1, offline": {set: [[bob, "no", "no", refused]]}}
    mark: {"srv1, offline": {bob: bad}}
  - caption: "Outcome: the cache carries the people who use a server through an outage. It also means a password changed in the directory isn't known on a server that is offline."
```

**Predict.** While `ldap1` is out of reach, will `id bob` on `srv1` still work?

**Task 4.** On `srv1`, make `ldap1` unreachable with a route that refuses its address, then sign in as
alice and as bob, look bob up, and remove the route:

```bash on:srv1
ip route add prohibit 10.20.0.11/32
ssh -n alice@localhost id
ssh -n bob@localhost id
id bob
ip route del prohibit 10.20.0.11/32
```

- `ip route add prohibit` makes the kernel refuse every packet to `ldap1`, as if the network to it were
  broken; nothing on `ldap1` changes.
- `ssh …@localhost` signs in to `srv1` from itself, so the test doesn't need `ws1`.

### What happened

```text
uid=10001(alice) gid=20001(staff) groups=20001(staff)
bob@localhost: Permission denied (publickey,password).
uid=10002(bob) gid=20002(ops) groups=20002(ops)
```

alice signed in from the cache. bob was refused after his three tries at the password, though it was right: SSSD had nothing to check
it against. `id bob` still worked, from the entry cached in Part 1. Once the route is gone, SSSD finds
`ldap1` again on its own and goes back online.

```quiz
question: "ldap1 is down. Who can sign in to srv1?"
choices:
  - text: "Nobody: the directory checks every password"
    why: "With cache_credentials, SSSD checks against the hash it kept at the last successful login."
  - text: "Anyone in the directory, because SSSD has the whole directory cached"
    why: "SSSD caches what it was asked for, and passwords only of people who signed in."
  - text: "People who signed in to srv1 before, with the password they used then"
    correct: true
    why: "Their entries and password hashes are in srv1's cache."
```

**Explore in the Runs tab.** After Task 4, the viewer's Runs tab times alice's SSH login to `srv1` from
`ws1`. Three levers change what the login meets: a delay on `ldap1`'s link, `srv1`'s cache marked out
of date, and `ldap1` out of reach. Pin a run, change one lever, run again, and compare.

In a test run of this lab a login took about 0.1 s with no delay. With 200 ms on every packet `ldap1`
sends, it took about 2 s with a warm cache, and about 3.4 s once the cache was marked out of date.

The
warm cache doesn't hide the delay: while `ldap1` answers, SSSD checks alice's password with a bind there
every time (`cached_auth_timeout` is 0 unless set, [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)), and the StartTLS and the bind cost several round trips.

The out-of-date cache adds the
searches for her entry and groups; the login after it was back to 2 s, because those answers were cached
again.

The surprise is `ldap1` out of reach: about 0.1 s, as fast as with no delay. The route refuses every
packet at once, so SSSD goes offline without waiting and checks the password against its cached hash.
Press **Reset** before you go on to the next lab.

<details class="deeper"><summary>Going deeper: the SSSD settings an administrator tunes</summary>

The lab's `sssd.conf` leaves most settings at their defaults. These are the ones offices change most,
with the defaults from sssd.conf(5) and sssd-ldap(5) for SSSD 2.10:

| Setting | Default | What it changes |
|---|---|---|
| `debug_level` (in any section) | `0x0070`, which is `2`: fatal, critical and serious failures only | how much each SSSD process writes to its own log in `/var/log/sssd`. Set `debug_level = 6` in `[domain/harbor]` and restart SSSD, and the domain log traces each operation (level 6 is "trace messages for operation functions"); set it back afterwards, because the logs grow fast |
| `offline_credentials_expiration` | `0`, no limit | how many days after the last online login a cached password still works offline. An office that disables leavers wants a limit here: the cache is the one place a disabled password keeps working |
| `offline_failed_login_attempts`, `offline_failed_login_delay` | `0` (no limit), `5` minutes | how many wrong passwords SSSD takes offline, and the pause after them |
| `cached_auth_timeout` | `0`, off | how long a cached password is trusted while online, without a bind to the directory |
| `entry_cache_timeout` | `5400` s | how long a cached user or group is trusted before SSSD asks again (`ldap-directory-sudo`, Part 4) |
| `access_provider = ldap` with `ldap_access_filter` | `access_provider = permit` | a login rule kept in the directory instead of on each server, such as `ldap_access_filter = (departmentNumber=ops)`; `ldap-directory-accounts` uses the same provider for locked accounts |

SSSD can also hand `sshd` the public keys of a person kept in the directory:
`AuthorizedKeysCommand /usr/bin/sss_ssh_authorizedkeys` in `sshd_config` makes sshd ask SSSD for them
([sss_ssh_authorizedkeys(1)](https://manpages.debian.org/trixie/sssd-common/sss_ssh_authorizedkeys.1.en.html)). It needs an attribute for the keys in the people's entries, so a schema for
it on the directory server, which Harbor's directory doesn't have.

</details>

## Summary

- You connected two servers to the directory with SSSD, so people who exist only in the directory can sign in with the one password it holds.
- NSS and PAM ask SSSD two separate questions: who is this user, answered by a search as the service account, and is the password right, answered by a bind as the person.
- SSSD never reads a password hash; the directory server checks the password, and slapd's log shows both the service account's bind and alice's.
- The configuration file holds the service account's password, so it belongs to root and only root may read it.
- The access provider decides who may use a server after the password is checked, which is how srv2 lets in only the operations group while srv1 lets in everyone.
- A right password can still be refused at the account step: ssh says only that the connection closed, and the reason is in the server's log.
- With the directory out of reach, alice signed in from the cache and bob, who had never signed in to that server, could not.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SSSD | the local daemon between the programs that ask about users and the directory | Two questions, two paths |
| Name Service Switch (NSS) | the part of Linux that answers "who is this user?" | Two questions, two paths |
| Pluggable Authentication Modules (PAM) | the part of Linux that answers "is this password right, and may they log in?" | Two questions, two paths |
| Domain (SSSD) | a named section of SSSD's configuration that says where users and passwords come from | sssd.conf |
| Credential cache | the hash SSSD keeps of each password that worked, for when the directory can't be reached | The cache |
| Offline | SSSD's state when no directory server answers: it answers from its cache and keeps probing the servers | The cache |
| Access provider | the part of SSSD that answers whether this person may use this server | Part 3 — Who may sign in where |
| Account step | PAM's check, after the password, of whether the person may sign in here | Part 3 — Who may sign in where |
| InfoPipe responder | an extra SSSD service for programs that speak D-Bus, which SSSD's own tool asks | Part 3 — Who may sign in where |

## Verify

```console
labctl check ldap-directory-sssd
```

## Security lens

- **The password check stays on the directory.** Servers never read hashes; they bind as the person.
  A server that is broken into gives away the service account's read-only password, not everyone's.
- **sssd.conf is a secret.** It holds `ldap_default_authtok`; keep it root-only, as SSSD insists.
- **Access per server.** A directory account should not open every server. Name the groups each server
  allows, and refuse the rest.
- **The cache is a trade-off.** It keeps people working through an outage, and it keeps a disabled
  person's old password working on an offline server until it reconnects. `ldap-directory-sudo` and the
  operations module come back to how long a change takes to reach every server.

## Further consideration

1. `ldap_tls_reqcert` could be `allow`. What would an impostor on the LAN then collect at every login?
2. Both servers name only `ldap1`. What happens to new logins, and to people who have never signed in, if
   `ldap1` is down for a day? The last lab of this series answers it.
3. `simple_allow_groups` is on each server. What are the advantages of keeping that decision on the
   server, and of keeping it in the directory instead (for example with `ldap_access_filter`)?

## Reference

- [Marko Myllynen, "SSSD: System Security Services Daemon", LWN.net, September 27, 2011](https://lwn.net/Articles/457415/):
  SSSD's origins in FreeIPA, its codename, Fedora 11, and the problems it addressed (caching, offline
  sign-in, one connection) (Introduction)
- [Fedora Project, Features/SSSD](https://fedoraproject.org/wiki/Features/SSSD): the feature's owners and
  targeted release (Introduction)
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)
- [sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)
- [sssd-simple(5)](https://manpages.debian.org/trixie/sssd-common/sssd-simple.5.en.html)
- [pam_mkhomedir(8)](https://manpages.debian.org/trixie/libpam-runtime/pam_mkhomedir.8.en.html)
- [pam-auth-update(8)](https://manpages.debian.org/trixie/libpam-runtime/pam-auth-update.8.en.html)
- [nsswitch.conf(5)](https://manpages.debian.org/trixie/manpages/nsswitch.conf.5.en.html)
- [sss_ssh_authorizedkeys(1)](https://manpages.debian.org/trixie/sssd-common/sss_ssh_authorizedkeys.1.en.html)
- [sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html)
- [sssd-ifp(5)](https://manpages.debian.org/trixie/sssd-dbus/sssd-ifp.5.en.html): the InfoPipe responder
- [SSSD documentation, introduction](https://sssd.io/docs/introduction.html): the cache and offline sign-in; the directory servers SSSD is the client of (Introduction)
