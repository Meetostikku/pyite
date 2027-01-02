# Building the realm

## Introduction

**What this lab is about.** `krb-primer` tells Kerberos's story: a protocol from the Massachusetts
Institute of Technology (MIT)'s Project Athena that replaces a password at every server with tickets from
one trusted server, the Key Distribution Center (KDC). Before anyone can get a ticket, there has to be a
realm. Each organization that runs a Kerberos server sets up its own realm, and the realm's name is part of
every principal's name (Request for Comments (RFC) 4120 §1.2). This lab builds Harbor's realm, `HARBOR.TEST`, from nothing.

**The problem a KDC has to solve.** The KDC holds the database of every principal and its secret key, and
RFC 4120 expects the authentication servers to run on physically secure hosts for that reason (§1.1). The
database is locked with a master key, and a copy of that key in a stash file lets the KDC start by itself
after a reboot (MIT, Installing KDCs); Part 1 sets both up.

**Where it's used today.** The KDC you build is MIT's own, which the MIT Kerberos team still develops and
releases ([MIT Kerberos](https://web.mit.edu/kerberos/)); this lab runs the version in Debian 13's
packages. Windows Server builds the same protocol into Active Directory, with a KDC on every domain
controller ([Microsoft Learn, Kerberos authentication overview](https://learn.microsoft.com/en-us/windows-server/security/kerberos/kerberos-authentication-overview)).

**Where this lab fits.** This is the first of the seven `krb-tickets` labs in the Kerberos module,
`id-kerberos`, after the readings `krb-primer` and `krb-reading-trust`. All seven share one office network.
Next, `krb-tickets-ssh` gives `srv1` a key and signs alice in with a ticket; `krb-tickets-web`,
`krb-tickets-time-dns`, `krb-tickets-keys`, `krb-tickets-replica` and `krb-tickets-crossrealm` follow, and
`krb-troubleshooting` comes after the series.

## Before you start

- `krb-reading-trust`: long-term keys and session keys, the `krbtgt` key that locks every ticket-granting
  ticket (TGT), encryption types (enctypes), and how pre-authentication protects the first exchange. It
  builds on `krb-primer`, which explains the Authentication Service (AS) exchange this lab watches. Today
  you build the realm those readings describe.

## Scenario

Harbor's office is moving its sign-ins to Kerberos. The Key Distribution Center (KDC), `kdc1`, has Kerberos
from the Massachusetts Institute of Technology (MIT) installed, but nothing is set up: no realm, no
database, both services off. Today you create the realm `HARBOR.TEST` on `kdc1`, add principals for alice,
bob and an administrator, get alice's first ticket on `ws1`, renew it, and give the people a password policy
with a lockout.

| Node | Role today |
|---|---|
| `kdc1` | the KDC (`krb5kdc`) and the administration service (`kadmind`) for `HARBOR.TEST` |
| `ws1` | alice's workstation, with the Kerberos client tools `kinit`, `klist` and `kdestroy` |
| `ns1` | the office's Domain Name System (DNS) server for `harbor.test` |
| `kdc2` | a second KDC, idle until `krb-tickets-replica` |
| `kdc3` | the partner company's machine, idle until `krb-tickets-crossrealm` |
| `srv1`, `web1` | a server and the intranet; they join the realm in the next labs |
| `sw1` | the office switch |

**Lab credentials** (lab-local test values): the KDC master key `Master-2026`; alice `Alice-2026`,
bob `Bob-2026` (`Harbor-Bob-2027` from Task 5 on), and alice's administrator principal `alice/admin` `Admin-2026`.

> **What's real here.** MIT Kerberos 1.21.3 from Debian 13's own packages, configured as on any Debian KDC.

## Concepts for this lab

### What a realm is made of

MIT Kerberos splits the server into two daemons, one that answers ticket requests and one that takes changes
to the database. A realm can also have several KDCs: replica KDCs provide ticket-granting service while the
primary KDC holds the writable copy of the database and takes all changes (MIT, Installing KDCs). This lab
builds the primary.

The database is locked with a **master key**. The master key kept in a stash file lets the KDC start without
someone typing the key each time; without a stash file it prompts at every start, so it can't start by
itself after a reboot (MIT, Installing KDCs).

Here is what each piece on `kdc1` does:

| Piece | Where | Does |
|---|---|---|
| `kdc.conf` | `/etc/krb5kdc/kdc.conf` | the KDC's settings, one block per realm (MIT kdc.conf docs) |
| the database | `/var/lib/krb5kdc/principal` | every principal and its keys, themselves locked with the **master key** |
| the stash file | `/etc/krb5kdc/stash` | a copy of the master key on disk, so the KDC can start by itself |
| `kadm5.acl` | `/etc/krb5kdc/kadm5.acl` | which principals may change the database through `kadmind` |
| `krb5kdc` | User Datagram Protocol (UDP) and Transmission Control Protocol (TCP) port 88 | answers AS and Ticket-Granting Service (TGS) requests |
| `kadmind` | TCP 749, and 464 for password changes | remote administration and `kpasswd` (MIT defaults page) |

### kdc.conf

The file has a `[kdcdefaults]` section for the whole KDC and a `[realms]` section with one block per realm.
Every line you write here sets a realm-wide setting ([MIT kdc.conf
docs](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kdc_conf.html)):

- The KDC listens on both UDP and TCP port 88. When a reply cannot be sent over UDP, the KDC returns
  KRB_ERR_RESPONSE_TOO_BIG so the client retries over TCP (RFC 4120 §7.2.1).
- The lifetime caps limit how long a ticket stays valid.
- Enctypes from the Advanced Encryption Standard (AES) only mean no legacy keys are created.
- Pre-authentication is required.

Line by line:

| Line | Means |
|---|---|
| `kdc_listen = 88`, `kdc_tcp_listen = 88` | listen on port 88, UDP and TCP; 88 is also the default |
| `database_name`, `key_stash_file`, `acl_file` | where the three files above are |
| `max_life = 10h 0m 0s` | no ticket in this realm lasts longer than 10 hours (MIT's default is 24 hours) |
| `max_renewable_life = 7d 0h 0m 0s` | a ticket may be renewed for at most 7 days (MIT's default, 0, means never) |
| `supported_enctypes = aes256-cts-hmac-sha1-96:normal aes128-cts-hmac-sha1-96:normal` | the keys each new principal gets: AES only, MIT's own default made explicit |
| `default_principal_flags = +preauth` | every principal created from now on must pre-authenticate |

### Principals and the two kadmins

A principal is a name in the realm: `alice@HARBOR.TEST`, or with an **instance** after a slash,
`alice/admin@HARBOR.TEST`. Harbor gives each administrator a separate `/admin` principal with its own
password, so alice's everyday ticket can't change the database. MIT's `kadmin` expects that habit: without
`-p`, it signs in as your name plus `/admin` (MIT kadmin docs).

There are two programs to manage principals (MIT kadmin docs):

- `kadmin.local` runs on the KDC and opens the database directly, with no Kerberos at all, so MIT uses it to
  create the first administrative principals before the admin daemon is running (MIT, Installing KDCs).
- `kadmin` runs anywhere and talks to `kadmind` over the network, signing in as a principal such as
  `alice/admin`. `kadmind` then checks `kadm5.acl` before it does anything.

In `kadm5.acl`, the line `*/admin@HARBOR.TEST *` gives every `/admin` principal every right except extracting
keys, which must be granted on its own; MIT says extraction "must be handled with great care to avoid
disclosure of important keys" such as those of the krbtgt principals (MIT kadm5.acl docs).

### How long a ticket lasts

`kinit` asks for a lifetime, and the KDC grants the earliest of what was asked, the client principal's
maximum, the service principal's maximum (for a TGT, `krbtgt`'s), and the realm's maximum (RFC 4120
§3.1.3). Asking for more than the maximum gets the maximum, not an error (MIT kinit docs).

A **renewable** ticket has two end times: when it expires now, and the last moment it may be renewed. Before
it expires, the client asks the KDC to renew it, and gets a new ticket with a new session key and a later
expiry, without the password. A stolen ticket is then useful only until its next expiry, and at each renewal
the KDC may consult a hot-list and refuse to renew a ticket reported stolen (RFC 4120 §2.3).

## Part 1 — The realm's database and services

### The idea

Before there is a realm, `kdc1` has an empty database folder and Debian's sample settings for a realm
called `EXAMPLE.COM`. You replace the settings with Harbor's, create the database with `kdb5_util`,
which also makes the master key and its stash, and start the two services.

```show
title: "kdc1 before and after the realm"
text: "Step through what appears on kdc1 as you write kdc.conf, create the database and start the services."
simplifies: "Only the files and ports this lab checks are shown; the database's lock file is left out."
scene:
  type: table
  from: "krb-tickets-realm, MIT Kerberos 1.21.3 on kdc1: ls -la, ss -lnup, ss -lntp"
tables:
  "kdc1":
    columns: [piece, state]
    rows:
      - [/etc/krb5kdc/kdc.conf, "Debian's, for EXAMPLE.COM"]
      - [/var/lib/krb5kdc, empty]
      - [krb5kdc, disabled]
      - [kadmind, disabled]
simulate:
  - caption: "Before: Debian's kdc.conf names EXAMPLE.COM, the database folder is empty, and both services are disabled. kadmin.local can't open a database that isn't there."
    mark: {"kdc1": {/var/lib/krb5kdc: bad}}
  - caption: "You write Harbor's kdc.conf for HARBOR.TEST and the one-line kadm5.acl."
    tables: {"kdc1": {set: [[/etc/krb5kdc/kdc.conf, "HARBOR.TEST, 10h, +preauth"], [/etc/krb5kdc/kadm5.acl, "*/admin@HARBOR.TEST *"]]}}
  - caption: "kdb5_util create -s makes the database, locked with the master key from Master-2026, and the stash file holding that key. Its first principals are K/M (the master key), krbtgt and kadmind's own."
    tables: {"kdc1": {set: [[/var/lib/krb5kdc, "principal, principal.kadm5"], [/etc/krb5kdc/stash, "master key, root only"]]}}
    mark: {"kdc1": {/var/lib/krb5kdc: ok}}
  - caption: "systemctl enable --now starts krb5kdc on UDP and TCP 88, and kadmind on TCP 749 and on 464, UDP and TCP, for password changes."
    tables: {"kdc1": {set: [[krb5kdc, "running: 88 UDP+TCP"], [kadmind, "running: 749 TCP, 464 UDP+TCP"]]}}
    mark: {"kdc1": {krb5kdc: ok, kadmind: ok}}
  - caption: "Outcome: a realm with a database and no people yet. Part 2 adds them."
```

**Predict.** `kdb5_util create` makes a database with no users in it. Which principals will
`listprincs` show anyway, and why does the KDC need each?

**Task 1.** On `kdc1`, look at what is there first:

```bash on:kdc1
ls -la /etc/krb5kdc /var/lib/krb5kdc
cat /etc/krb5kdc/kdc.conf
systemctl is-enabled krb5-kdc krb5-admin-server
kadmin.local -q listprincs
```

Then write Harbor's settings, create the database, and start the services:

```bash on:kdc1
cat > /etc/krb5kdc/kdc.conf <<'CONF'
[kdcdefaults]
    kdc_listen = 88
    kdc_tcp_listen = 88

[realms]
    HARBOR.TEST = {
        database_name = /var/lib/krb5kdc/principal
        key_stash_file = /etc/krb5kdc/stash
        acl_file = /etc/krb5kdc/kadm5.acl
        max_life = 10h 0m 0s
        max_renewable_life = 7d 0h 0m 0s
        supported_enctypes = aes256-cts-hmac-sha1-96:normal aes128-cts-hmac-sha1-96:normal
        default_principal_flags = +preauth
    }
CONF
printf '*/admin@HARBOR.TEST *\n' > /etc/krb5kdc/kadm5.acl
kdb5_util create -s -r HARBOR.TEST
systemctl enable --now krb5-kdc krb5-admin-server
ls -la /etc/krb5kdc /var/lib/krb5kdc
ss -lnup | grep -E ':(88|464|749) '; ss -lntp | grep -E ':(88|464|749) '
```

- `kdb5_util create -s` prompts for the database master password: type `Master-2026` at each prompt.
  The lab's own solution script passes it with `-P` so it can run unattended; MIT warns that `-P` can
  show the password to other users in the process list (MIT kdb5_util docs).
- `-r HARBOR.TEST` names the realm; `-s` also writes the stash file named by `key_stash_file`.
- `krb5-admin-server` is Debian's name for the `kadmind` service.

### What happened

Before:

```text
/etc/krb5kdc:
total 16
drwx------ 2 root root 4096 Dec 25 22:57 .
drwxr-xr-x 1 root root 4096 Dec 25 23:02 ..
-rw-r--r-- 1 root root  508 Dec 25 22:57 kdc.conf

/var/lib/krb5kdc:
total 12
drwx------ 2 root root 4096 Nov 15 15:22 .
drwxr-xr-x 1 root root 4096 Dec 25 23:02 ..
disabled
disabled
kadmin.local: Cannot open DB2 database '/var/lib/krb5kdc/principal': No such file or directory while initializing kadmin.local interface
```

Debian's own `kdc.conf`, from the same image, trimmed:

```text
[kdcdefaults]
    kdc_ports = 750,88

[realms]
    EXAMPLE.COM = {
        database_name = /var/lib/krb5kdc/principal
        admin_keytab = FILE:/etc/krb5kdc/kadm5.keytab
        acl_file = /etc/krb5kdc/kadm5.acl
        key_stash_file = /etc/krb5kdc/stash
        kdc_ports = 750,88
        max_life = 10h 0m 0s
        max_renewable_life = 7d 0h 0m 0s
        #master_key_type = aes256-cts
        #supported_enctypes = aes256-cts:normal aes128-cts:normal
        default_principal_flags = +preauth
    }
```

Debian's file is close to Harbor's: the same limits, and `+preauth` too, which MIT itself doesn't turn on.
It is for a realm that doesn't exist here, though, and it uses `kdc_ports`, which MIT's kdc.conf docs mark
deprecated: `kdc_listen`, new in release 1.15, replaces it, and since 1.15 `kdc_ports` means the same only
where `kdc_listen` isn't set. Harbor's file listens on 88 alone, the
standard port.

`kdb5_util create` prints the realm and the name of the master key's principal:

```text
Initializing database '/var/lib/krb5kdc/principal' for realm 'HARBOR.TEST',
master key name 'K/M@HARBOR.TEST'
```

After:

```text
/etc/krb5kdc:
total 28
drwx------ 1 root root 4096 Dec 24 01:06 .
drwxr-xr-x 1 root root 4096 Dec 24 01:06 ..
-rw-r--r-- 1 root root   22 Dec 24 01:06 kadm5.acl
-rw-r--r-- 1 root root  526 Dec 24 01:06 kdc.conf
-rw------- 1 root root   76 Dec 24 01:06 stash

/var/lib/krb5kdc:
total 28
drwx------ 1 root root 4096 Dec 24 01:06 .
drwxr-xr-x 1 root root 4096 Dec 24 01:06 ..
-rw------- 1 root root 8192 Dec 24 01:06 principal
-rw------- 1 root root 8192 Dec 24 01:06 principal.kadm5
-rw------- 1 root root    0 Dec 24 01:06 principal.kadm5.lock
-rw------- 1 root root    0 Dec 24  2026 principal.ok
UNCONN 0      0            0.0.0.0:88         0.0.0.0:*    users:(("krb5kdc",pid=463,fd=8))
UNCONN 0      0            0.0.0.0:464        0.0.0.0:*    users:(("kadmind",pid=462,fd=8))
UNCONN 0      0               [::]:88            [::]:*    users:(("krb5kdc",pid=463,fd=9))
UNCONN 0      0               [::]:464           [::]:*    users:(("kadmind",pid=462,fd=9))
LISTEN 0      5            0.0.0.0:88         0.0.0.0:*    users:(("krb5kdc",pid=463,fd=10))
LISTEN 0      5            0.0.0.0:464        0.0.0.0:*    users:(("kadmind",pid=462,fd=10))
LISTEN 0      2            0.0.0.0:749        0.0.0.0:*    users:(("kadmind",pid=462,fd=12))
LISTEN 0      5               [::]:88            [::]:*    users:(("krb5kdc",pid=463,fd=11))
LISTEN 0      5               [::]:464           [::]:*    users:(("kadmind",pid=462,fd=11))
LISTEN 0      2               [::]:749           [::]:*    users:(("kadmind",pid=462,fd=13))
```

The database files and the stash are readable by root only (`-rw-------`): together they are every key
in the realm. `krb5kdc` holds port 88 for UDP (`UNCONN`, as `ss` shows a UDP socket) and TCP (`LISTEN`);
`kadmind` holds 464 both ways and 749 on TCP alone. `kdb5_util create` refuses to run over a database
that is already there (MIT kdb5_util docs), so a second run can't wipe the realm by accident:

```text
kdb5_util: Cannot open DB2 database '/var/lib/krb5kdc/principal': File exists while creating database '/var/lib/krb5kdc/principal'
```

```quiz
question: "kdc1 reboots. Why does the KDC start again without anyone typing Master-2026?"
choices:
  - text: "kdb5_util create -s wrote the master key to the stash file, and the KDC reads it from there"
    correct: true
    why: "That is what -s is for. Without a stash file the KDC asks for the master key at every start (MIT, Installing KDCs)."
  - text: "The master key isn't needed after the database is created"
    why: "Every key in the database is locked with the master key; the KDC needs it to read any of them."
  - text: "systemctl keeps the password from the first start"
    why: "systemd stores no passwords; the key comes from /etc/krb5kdc/stash."
```

## Part 2 — Principals, and pre-authentication for all of them

### The idea

A realm with only service principals has nobody to sign in. You add alice and bob, and alice's separate
administrator principal, with `kadmin.local` on `kdc1`. Because `kdc.conf` now says
`default_principal_flags = +preauth`, each of them is created requiring pre-authentication, without a
flag on the command line. `getprinc` shows what the KDC knows about a principal: its limits, its key
version number (kvno) and the enctype of each key.

```show
title: "The principals of HARBOR.TEST"
text: "Step through the realm's principals as kdb5_util and kadmin.local create them."
simplifies: "Only the attributes this lab talks about are shown; listprincs and getprinc print more."
scene:
  type: table
  from: "krb-tickets-realm, MIT Kerberos 1.21.3 on kdc1: kadmin.local listprincs and getprinc"
tables:
  "HARBOR.TEST":
    columns: [principal, made by, keys, attributes]
    rows: []
simulate:
  - caption: "kdb5_util create made the realm's own principals: K/M for the master key, krbtgt whose key locks every TGT, and two for kadmind."
    tables: {"HARBOR.TEST": {set: [["K/M@HARBOR.TEST", kdb5_util, master key, ""], ["krbtgt/HARBOR.TEST@HARBOR.TEST", kdb5_util, "vno 1: aes256, aes128", "REQUIRES_PRE_AUTH LOCKDOWN_KEYS"], ["kadmin/admin, kadmin/changepw", kdb5_util, "", ""]]}}
  - caption: "addprinc alice asks for her password twice. Her keys are made from Alice-2026, one per enctype in supported_enctypes, and default_principal_flags adds REQUIRES_PRE_AUTH."
    tables: {"HARBOR.TEST": {set: [["alice@HARBOR.TEST", kadmin.local, "vno 1: aes256, aes128", REQUIRES_PRE_AUTH]]}}
    mark: {"HARBOR.TEST": {"alice@HARBOR.TEST": ok}}
  - caption: "bob, and alice/admin with its own password, Admin-2026. alice/admin matches */admin@HARBOR.TEST in kadm5.acl; alice does not."
    tables: {"HARBOR.TEST": {set: [["bob@HARBOR.TEST", kadmin.local, "vno 1: aes256, aes128", REQUIRES_PRE_AUTH], ["alice/admin@HARBOR.TEST", kadmin.local, "vno 1: aes256, aes128", "REQUIRES_PRE_AUTH, kadm5.acl: *"]]}}
    mark: {"HARBOR.TEST": {"alice/admin@HARBOR.TEST": ok}}
  - caption: "Outcome: seven principals. Three are people; every principal that a password could unlock must pre-authenticate."
```

**Predict.** `getprinc alice` and `getprinc krbtgt/HARBOR.TEST` will each show a maximum ticket life.
Will they be the same, and where will the value come from?

**Task 2.** On `kdc1`, add the three principals. Each `addprinc` asks for the password twice: type
`Alice-2026`, `Bob-2026` and `Admin-2026`:

```bash on:kdc1
kadmin.local -q "addprinc alice"
kadmin.local -q "addprinc bob"
kadmin.local -q "addprinc alice/admin"
```

Then read the realm back:

```bash on:kdc1
kadmin.local -q listprincs
kadmin.local -q "getprinc alice"
kadmin.local -q "getprinc krbtgt/HARBOR.TEST"
cat /etc/krb5kdc/kadm5.acl
```

- `-q` runs one command and exits; without it `kadmin.local` gives you a `kadmin.local:` prompt.
- The lab's solution script uses `addprinc -pw <password>` so it needs no typing. MIT warns that `-pw`
  in a script can show the password in the process list (MIT kadmin docs).

### What happened

```text
Authenticating as principal root/admin@HARBOR.TEST with password.
K/M@HARBOR.TEST
alice/admin@HARBOR.TEST
alice@HARBOR.TEST
bob@HARBOR.TEST
kadmin/admin@HARBOR.TEST
kadmin/changepw@HARBOR.TEST
krbtgt/HARBOR.TEST@HARBOR.TEST
```

`root/admin` isn't in the list, and nothing was checked: `kadmin.local` makes up a name from your user
name plus `/admin` (MIT kadmin docs, `-p`), and then opens the database directly, as root on `kdc1`.
That is why only root on the KDC should ever be able to run it.

```text
Principal: alice@HARBOR.TEST
Expiration date: [never]
Last password change: Thu Dec 24 01:06:33 UTC 2026
Password expiration date: [never]
Maximum ticket life: 0 days 10:00:00
Maximum renewable life: 7 days 00:00:00
Last modified: Thu Dec 24 01:06:33 UTC 2026 (root/admin@HARBOR.TEST)
Last successful authentication: Thu Dec 24 01:06:33 UTC 2026
Last failed authentication: [never]
Failed password attempts: 0
Number of keys: 2
Key: vno 1, aes256-cts-hmac-sha1-96
Key: vno 1, aes128-cts-hmac-sha1-96
MKey: vno 1
Attributes: REQUIRES_PRE_AUTH
Policy: [none]
```

```text
Principal: krbtgt/HARBOR.TEST@HARBOR.TEST
Expiration date: [never]
Last password change: [never]
Password expiration date: [never]
Maximum ticket life: 0 days 10:00:00
Maximum renewable life: 7 days 00:00:00
Last modified: Thu Dec 24 01:06:32 UTC 2026 (db_creation@HARBOR.TEST)
Last successful authentication: [never]
Last failed authentication: [never]
Failed password attempts: 0
Number of keys: 2
Key: vno 1, aes256-cts-hmac-sha1-96
Key: vno 1, aes128-cts-hmac-sha1-96
MKey: vno 1
Attributes: REQUIRES_PRE_AUTH LOCKDOWN_KEYS
Policy: [none]
```

alice has two keys, both key version 1, one for each AES enctype in `supported_enctypes`. `MKey: vno 1`
is the version of the master key that locks them. Both principals carry the realm's 10 hours and 7 days,
the values from `kdc.conf`. alice's `Last successful authentication` is filled in because this run had
already done Task 3; MIT updates that field only for principals that require pre-authentication (MIT
kdc.conf docs, `disable_last_success`). `krbtgt` also has `LOCKDOWN_KEYS`: `kadmind` refuses to hand out,
change by password, rename or delete its keys (MIT kadmin docs, `lockdown_keys`).

```text
*/admin@HARBOR.TEST *
```

```quiz
question: "alice signs in to kadmin from ws1 as alice@HARBOR.TEST, not alice/admin. What may she change in the database?"
choices:
  - text: "Nothing: kadm5.acl gives rights only to principals that match */admin@HARBOR.TEST"
    correct: true
    why: "kadmind checks the ACL for every request, and alice@HARBOR.TEST matches no line."
  - text: "Everything, because she is a principal in the realm"
    why: "Being in the realm lets her get tickets; changing the database takes a line in kadm5.acl."
  - text: "Everything, if she types her password correctly"
    why: "The password proves she is alice; the ACL decides what alice may do."
```

## Part 3 — alice's first ticket, and a wrong password

### The idea

On `ws1`, `kinit` runs the AS exchange with `kdc1` and puts alice's TGT in her credential cache. Because
alice must pre-authenticate, the exchange takes two round trips: the KDC first refuses a request that
carries no proof, with a Kerberos error message (KRB-ERROR), and tells the client how to make one. With a
wrong password the proof fails, and it is the KDC that says no, before it has sent anything locked with
alice's key.

```show
title: "kinit alice, with pre-authentication"
text: "Step through ws1 asking kdc1 for alice's TGT, first with a wrong password, then with the right one."
simplifies: "Nonces, times and most fields are left out. The error's METHOD-DATA is shortened to the hint the client uses."
scene:
  type: ladder
  from: "RFC 4120 §3.1, §3.1.3, §5.2.7.2 and §7.5.9; kinit output from krb-tickets-realm, MIT Kerberos 1.21.3"
  parties: [{ws1: "ws1 (kinit alice)"}, {kdc: "kdc1 (krb5kdc)"}]
simulate:
  - caption: "kinit sends an AS request for krbtgt/HARBOR.TEST with no pre-authentication data."
    send: [{from: ws1, to: kdc, label: "AS-REQ (no padata)"}]
  - caption: "alice requires pre-authentication, so the KDC answers with an error that lists the methods it accepts, with the enctype and salt to make her key."
    send: [{from: kdc, to: ws1, label: "KRB-ERROR PREAUTH_REQUIRED (25)",
            pdu: {proto: KRB-ERROR, error-code: "KDC_ERR_PREAUTH_REQUIRED (25)", e-data: METHOD-DATA, hint: "PA-ETYPE-INFO2 (etype, salt)"}, tag: [error-code]}]
  - caption: "kinit asks for the password. A wrong one makes a wrong key, and the current time is locked with it."
    send: [{from: ws1, to: kdc, label: "AS-REQ + PA-ENC-TIMESTAMP (wrong key)"}]
  - caption: "The KDC can't unlock the timestamp with alice's real key: pre-authentication failed. kinit prints Password incorrect."
    send: [{from: kdc, to: ws1, label: "KRB-ERROR PREAUTH_FAILED (24)",
            pdu: {proto: KRB-ERROR, error-code: "KDC_ERR_PREAUTH_FAILED (24)"}, tag: [error-code]}]
    mark: {ws1: "Password incorrect"}
  - caption: "Second try with Alice-2026: the same first refusal, then a timestamp locked with the right key."
    send: [{from: ws1, to: kdc, label: "AS-REQ (no padata)"}, {from: kdc, to: ws1, label: "KRB-ERROR PREAUTH_REQUIRED (25)"}, {from: ws1, to: kdc, label: "AS-REQ + PA-ENC-TIMESTAMP"}]
  - caption: "The timestamp unlocks: this is alice. Only now does the KDC send the AS reply, with her TGT."
    send: [{from: kdc, to: ws1, label: "AS-REP: TGT krbtgt/HARBOR.TEST"}]
    mark: {kdc: "timestamp ok", ws1: "TGT cached"}
  - caption: "Outcome: a wrong password is caught by the KDC, from proof made with the key. A name the KDC doesn't know gets KDC_ERR_C_PRINCIPAL_UNKNOWN (6) instead."
```

**Predict.** kinit prints a different message for a wrong password and for a name that isn't in the
realm. Which of the two errors also tells someone outside the office something about Harbor's realm?

**Task 3.** On `ws1`, become alice and get her TGT. Try a wrong password first, into a scratch cache,
then the right one, `Alice-2026`, into her own cache:

```bash on:ws1
su - alice
kinit -c FILE:/tmp/w alice
kinit alice
klist
kinit -c FILE:/tmp/w carol
exit
```

- At the first `kinit`, type any wrong password, such as `Wrong-2026`. `-c FILE:/tmp/w` writes to another
  credential cache, so alice's real one, `/tmp/krb5cc_1000`, is not touched (MIT kinit docs).
- `carol` isn't in the realm; type anything at the prompt, if one comes.
- Run `kinit` as alice, not as root: each user has their own cache, and `klist` reads yours.

Then do the same for bob, with `Bob-2026`:

```bash on:ws1
su - bob -c 'kinit bob; klist -f'
```

To see the exchange itself, open the viewer's timeline (Kerberos): it shows the KRB-ERROR from `kdc1`
before each AS reply. The KDC's own log goes to the journal on `kdc1`:
`journalctl -u krb5-kdc --since '-5 min'`.

### What happened

The wrong password, and the unknown name:

```text
Password for alice@HARBOR.TEST: 
kinit: Password incorrect while getting initial credentials
```

```text
kinit: Client 'carol@HARBOR.TEST' not found in Kerberos database while getting initial credentials
```

`Password incorrect` is MIT kinit's message for the KDC's KDC_ERR_PREAUTH_FAILED. The KDC decided it:
the timestamp locked with the wrong key didn't unlock (RFC 4120 §3.1.3). For carol, kinit didn't even ask
for a password: when carol isn't in the database, the KDC answers KDC_ERR_C_PRINCIPAL_UNKNOWN at
once. The consequence is user enumeration: anyone who can reach port 88 can tell valid principal names from
missing ones, which is why network access to the KDC and monitoring the KDC journal matter.

bob's cache:

```text
Ticket cache: FILE:/tmp/krb5cc_1001
Default principal: bob@HARBOR.TEST

Valid starting     Expires            Service principal
12/25/26 23:09:09  12/26/26 09:09:09  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 23:09:09, Flags: RIA
```

alice's looks the same, with her name and `/tmp/krb5cc_1000`, uid 1000's cache (bob is uid 1001). Neither
of them asked for a lifetime, so the client asked for its default, one day (`ticket_lifetime`, MIT
krb5.conf docs), and the KDC granted 10 hours, the realm's maximum. The ticket is renewable all the same,
until the day they asked for: MIT's KDC options default to RENEWABLE-OK (`kdc_default_options`, MIT
krb5.conf docs), which lets a KDC that can't grant the whole lifetime issue a renewable ticket that renews
until the time asked for instead (RFC 4120 §2.9.1, §5.4.1). Part 4 asks for more.

```quiz
question: "alice types her password wrong at kinit. Where is the mistake found, now that she must pre-authenticate?"
choices:
  - text: "On kdc1, when it can't unlock the encrypted timestamp with her stored key"
    correct: true
    why: "The KDC answers KDC_ERR_PREAUTH_FAILED (RFC 4120 §3.1.3), and kinit prints Password incorrect."
  - text: "On ws1, when the AS reply doesn't open"
    why: "That is how it works without pre-authentication. Here the KDC sends no AS reply until the proof checks out."
  - text: "In the timeline, which compares the passwords"
    why: "No password crosses the network; the timeline shows the KDC's error, not a comparison."
```

## Part 4 — Lifetimes, and renewing a ticket

### The idea

A TGT that lasts 10 hours means typing the password every morning, and a TGT stolen at noon works until
evening. A **renewable** TGT keeps both short: it still expires in 10 hours, but alice's client can
renew it, without her password, until its renew-until time. You ask for more than the realm allows, and
see what the KDC grants.

```show
title: "What alice asks for, what the KDC grants"
text: "Step through three kinit runs and the lifetimes kdc1 puts in each TGT."
simplifies: "Times are shown as durations from the moment of kinit; klist prints dates."
scene:
  type: table
  from: "krb-tickets-realm, MIT Kerberos 1.21.3: kinit and klist -f on ws1, max_life 10h on kdc1"
tables:
  "alice's TGT":
    columns: [command, asked, expires, renew until, flags]
    rows: []
simulate:
  - caption: "kinit -l 20h -r 3d: she asks for 20 hours and 3 days of renewing. The KDC cuts the lifetime to the realm's 10 hours; 3 days is within 7."
    tables: {"alice's TGT": {set: [["kinit -l 20h -r 3d", "20h, renew 3d", "+10h", "+3d", RIA]]}}
    mark: {"alice's TGT": {"kinit -l 20h -r 3d": ok}}
  - caption: "kinit -l 2d -r 30d: far more than the realm allows. The KDC grants its maximum, 10 hours and 7 days, without an error."
    tables: {"alice's TGT": {set: [["kinit -l 2d -r 30d", "2d, renew 30d", "+10h", "+7d", RIA]]}}
  - caption: "kinit -R: no password. The KDC issues a new TGT from the old one; renew-until stays where it was."
    tables: {"alice's TGT": {set: [["kinit -R", renewal, "+10h from now", "unchanged", ""]]}}
    mark: {"alice's TGT": {"kinit -R": ok}}
  - caption: "Outcome: the realm, not the client, sets the limits. A renewable TGT keeps a stolen ticket short-lived and alice's week to one password."
```

**Predict.** alice asks for a two-day ticket. Will kinit refuse, warn, or quietly give her less?

**Task 4.** On `ws1`, as alice, ask for a 20-hour TGT that is renewable for 3 days (her password is
`Alice-2026`), and read its flags:

```bash on:ws1
su - alice
kinit -l 20h -r 3d alice
klist -f
```

Then ask for far more than the realm allows, and renew:

```bash on:ws1
kinit -l 2d -r 30d alice
klist -f
kinit -R
klist
exit
```

- `-l` is the lifetime asked for and `-r` the renewable life; `-R` renews the TGT in the cache, and
  works only while it hasn't expired (MIT kinit docs).
- `klist -f` adds the ticket's flags (MIT klist docs).

### What happened

```text
Ticket cache: FILE:/tmp/krb5cc_1000
Default principal: alice@HARBOR.TEST

Valid starting     Expires            Service principal
12/24/26 01:06:33  12/24/26 11:06:33  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/27/26 01:06:33, Flags: RIA
```

She asked for 20 hours and got 10, the realm's `max_life`; the 3 days of renewing she got in full.
The flags are `R` renewable, `I` initial (from the AS exchange, not the TGS), and `A` pre-authenticated
(MIT klist docs). There is no `F`: MIT clients don't ask for forwardable tickets unless told to
(`forwardable`, MIT krb5.conf docs).

```text
Ticket cache: FILE:/tmp/krb5cc_1000
Default principal: alice@HARBOR.TEST

Valid starting     Expires            Service principal
12/24/26 01:06:34  12/24/26 11:06:34  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/31/26 01:06:34, Flags: RIA
```

Two days and thirty days became 10 hours and 7 days, the realm's maximums, with no error or warning
(RFC 4120 §3.1.3; MIT kinit docs). After `kinit -R`:

```text
Ticket cache: FILE:/tmp/krb5cc_1000
Default principal: alice@HARBOR.TEST

Valid starting     Expires            Service principal
12/24/26 01:06:34  12/24/26 11:06:34  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/31/26 01:06:34
```

The renewal ran within the same second, so the times look the same; renewed later in the day, the new
expiry is 10 hours from the renewal. `renew until` never moves: after 12/31 she types her password again
(RFC 4120 §2.3). This `klist` had no `-f`, so it shows no flags.

```quiz
question: "alice renews her TGT every few hours. When must she type her password again?"
choices:
  - text: "When the renew-until time is reached, or if she lets the ticket expire before renewing it"
    correct: true
    why: "A renewal gives a new expiry but never a later renew-until, and an expired ticket can't be renewed (RFC 4120 §2.3, MIT kinit docs)."
  - text: "Never, as long as she keeps renewing"
    why: "renew-until is fixed when the TGT is first issued; here it is at most 7 days."
  - text: "Every 10 hours"
    why: "That is what renewing avoids: a renewal needs only the TGT, not the password."
```

**A note on clocks.** Every Kerberos message carries times, and MIT allows a difference of 300 seconds
(`clockskew`, MIT krb5.conf docs). In a test of this lab's image, `kinit` run under `faketime -f +10m`
(a clock 10 minutes ahead) still got a ticket; with `kdc_timesync = 0` added to `krb5.conf`, the same
run said:

```text
kinit: Clock skew too great while getting initial credentials
```

`kdc_timesync`, on by default, lets the client correct for the difference it sees with the KDC, in the
library only, never on the system clock (MIT krb5.conf docs). `krb-tickets-time-dns` comes back to
clocks, and to servers, which that setting doesn't help.

## Part 5 — A password policy, a lockout, and kpasswd

### The idea

Pre-authentication stops offline guessing, but an attacker can still guess passwords online by sending AS
requests to port 88 over and over. MIT puts the rules for password strength, and for throttling failed
attempts, in a **policy** that principals refer to by name (MIT kadmin docs, `add_policy`).

MIT notes two limits of lockout. It works only for principals with the +requires_preauth flag. And lockout
state is not replicated by kprop, the tool that copies the database to a replica KDC, or by incremental
propagation, so an attacker's attempts multiply across KDCs (MIT, Account lockout).

Each knob in Harbor's `people` policy controls one piece of it:

| Option | Here | Means (MIT kadmin docs) |
|---|---|---|
| `-minlength` | 12 | the shortest password allowed |
| `-minclasses` | 3 | at least 3 of the five classes: lower case, upper case, numbers, punctuation, whitespace |
| `-history` | 3 | the number of past keys kept, so they can't be used again |
| `-maxfailure` | 3 | failed sign-ins before the principal is locked |
| `-failurecountinterval` | 10m | failures further apart than this don't add up |
| `-lockoutduration` | 10m | how long a lock lasts; `modprinc -unlock` ends it at once |

Failures count only for principals that need pre-authentication, as all do here (MIT, Account lockout). bob
tries the password rules by changing his own with `kpasswd`, which asks for his current password and then
twice for the new one, and sends it to `kadmind` on port 464 (MIT kpasswd docs).

```show
title: "bob under the people policy"
text: "Step through bob's password change and three wrong passwords, as kdc1 counts them."
simplifies: "Each kinit and kpasswd is drawn as one line; the AS and kpasswd exchanges are left out."
scene:
  type: table
  from: "krb-tickets-realm, MIT Kerberos 1.21.3: kadmin.local on kdc1, kinit and kpasswd on ws1"
tables:
  "bob@HARBOR.TEST":
    columns: [step, result, failures]
    rows: []
simulate:
  - caption: "kpasswd with a 6-character password: the policy refuses it."
    tables: {"bob@HARBOR.TEST": {set: [["kpasswd: short1", refused, "0"]]}}
    mark: {"bob@HARBOR.TEST": {"kpasswd: short1": bad}}
  - caption: "kpasswd with Harbor-Bob-2027: 15 characters, four kinds. Accepted; his key is now version 2."
    tables: {"bob@HARBOR.TEST": {set: [["kpasswd: Harbor-Bob-2027", changed, "0"]]}}
    mark: {"bob@HARBOR.TEST": {"kpasswd: Harbor-Bob-2027": ok}}
  - caption: "Three wrong passwords within ten minutes: the third locks bob's principal."
    tables: {"bob@HARBOR.TEST": {set: [["3 wrong kinits", refused, "3"]]}}
  - caption: "Now even the right password is refused, until the lock runs out or an administrator unlocks him."
    tables: {"bob@HARBOR.TEST": {set: [["right password", "refused: locked", "3"]]}}
    mark: {"bob@HARBOR.TEST": {"right password": bad}}
  - caption: "modprinc -unlock bob sets the count back to 0, and his password works again."
    tables: {"bob@HARBOR.TEST": {set: [["after -unlock", "TGT", "0"]]}}
    mark: {"bob@HARBOR.TEST": {"after -unlock": ok}}
```

**Predict.** After three wrong passwords, what will `kinit` print when bob types the right one?

**Task 5.** On `kdc1`, make the policy and give it to alice and bob:

```bash on:kdc1
kadmin.local -q "addpol -minlength 12 -minclasses 3 -history 3 -maxfailure 3 -failurecountinterval 10m -lockoutduration 10m people"
kadmin.local -q "getpol people"
kadmin.local -q "modprinc -policy people alice"
kadmin.local -q "modprinc -policy people bob"
```

On `ws1`, as bob, change his password: first to `short1`, which the policy refuses, then to `Harbor-Bob-2027`.
Then type a wrong password three times, and the right one:

```bash on:ws1
su - bob
kpasswd
kpasswd
kinit bob
kinit bob
kinit bob
kinit bob
exit
```

- Each `kpasswd` asks `Password for bob@HARBOR.TEST:` (his current one, `Bob-2026`), then the new one twice.
- The first three `kinit`s get a wrong password, any you like; the fourth gets `Harbor-Bob-2027`.

Then read the KDC's side, and unlock him:

```bash on:kdc1
kadmin.local -q "getprinc bob"
journalctl -u krb5-kdc | grep 'bob@' | tail -5
kadmin.local -q "modprinc -unlock bob"
```

And on `ws1`, `su - bob -c 'kinit bob'` with `Harbor-Bob-2027` gets him a TGT. From here on bob's password
is `Harbor-Bob-2027`.

### What happened

`getpol people` shows the policy as `kdc1` stored it:

```text
Policy: people
Maximum password life: 0 days 00:00:00
Minimum password life: 0 days 00:00:00
Minimum password length: 12
Minimum number of password character classes: 3
Number of old keys kept: 3
Maximum password failures before lockout: 3
Password failure count reset interval: 0 days 00:10:00
Password lockout duration: 0 days 00:10:00
```

The two password lifetimes weren't set, so they show 0. The first `kpasswd`, with `short1`:

```text
Password for bob@HARBOR.TEST: 
Enter new password: 
Enter it again: 
Password change rejected: New password is too short.
Please choose a password which is at least 12 characters long.
```

In a test run `harborbob2027x`, with only two classes, was refused too. The second, `Harbor-Bob-2027`:

```text
Password for bob@HARBOR.TEST: 
Enter new password: 
Enter it again: 
Password changed.
```

`getprinc bob` now shows `Key: vno 2` for both enctypes, and `Last modified: ... (kadmind@HARBOR.TEST)`:
the change came over `kadmind`, not from an administrator. Then the four `kinit`s:

```text
kinit: Password incorrect while getting initial credentials
kinit: Password incorrect while getting initial credentials
kinit: Password incorrect while getting initial credentials
kinit: Client's credentials have been revoked while getting initial credentials
```

The fourth had the right password. On `kdc1`, `getprinc` shows `Failed password attempts: 3`; the
journal's last lines for bob, with the list of enctypes cut out, end like this:

```text
10.30.0.31: PREAUTH_FAILED: bob@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Preauthentication failed
10.30.0.31: NEEDED_PREAUTH: bob@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Additional pre-authentication required
10.30.0.31: PREAUTH_FAILED: bob@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Preauthentication failed
10.30.0.31: LOCKED_OUT: bob@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, Client's credentials have been revoked
```

`LOCKED_OUT`: the KDC refused bob without looking at his password (MIT, Account lockout). After `modprinc
-unlock bob`, `getprinc` shows `Failed password attempts: 0`, and his password works again.

```quiz
question: "Lockout state is not copied to a replica KDC by kprop (MIT, Account lockout). What does that mean for a guesser?"
choices:
  - text: "Each KDC counts its own failures, so with two KDCs a guesser can get up to twice the tries"
    correct: true
    why: "MIT: the number of attempts an attacker can make is multiplied by the number of KDCs."
  - text: "Nothing: the primary forwards every failure to the replicas"
    why: "kprop sends the database, not the KDC's failure counts."
  - text: "The replica locks everyone out"
    why: "Each KDC counts the failures it sees itself; an administrative unlock is what propagation carries."
```

## Summary

- A realm is a database of principals and their keys, a master key that locks those keys, and two daemons:
  one that answers ticket requests and one that takes changes.
- You built the realm on kdc1: its settings, its database, its master key and the stash file that lets the
  KDC start by itself.
- The realm's settings apply to everyone in it: the ports the KDC listens on, the longest ticket and
  renewal times, AES-only keys, and required pre-authentication for each principal created afterward.
- An administrator has a separate admin principal with its own password, so an everyday ticket can't
  change the database.
- With pre-authentication a wrong password is found by the KDC, before it has sent anything locked with
  the user's key. An unknown name gets a different answer, which lets an outsider test names.
- The KDC grants the shortest of the lifetimes that apply. Alice asked for more than the maximum and got
  the maximum, with no error.
- A renewable ticket is extended without the password until its renew-until time, which never moves.
- A password policy sets how strong a password must be and locks a principal after repeated failures. You
  saw it refuse bob even with the right password, until he was unlocked.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Realm | the principals one organization's Kerberos server holds; its name is part of every principal's name | What a realm is made of |
| Master key | the key that locks every principal's keys in the database | What a realm is made of |
| Stash file | a copy of the master key on disk, so the KDC can start by itself | What a realm is made of |
| Instance | the part of a principal's name after the slash, such as admin in alice's administrator principal | Principals and the two kadmins |
| Access control list for kadmind | the file that says which principals may change the database over the network | Principals and the two kadmins |
| Pre-authentication | proof made with the user's key, which the KDC demands before it sends a ticket | Part 3 — alice's first ticket, and a wrong password |
| Renewable ticket | a ticket with two end times: when it expires now, and the last moment it may be renewed | How long a ticket lasts |
| Password policy | named rules for password strength and failed attempts, which principals refer to | Part 5 — A password policy, a lockout, and kpasswd |
| Lockout | the KDC refuses a principal for a set time after too many failed sign-ins | Part 5 — A password policy, a lockout, and kpasswd |

## Verify

```console
labctl check krb-tickets-realm
```

## Security lens

- **The KDC is the realm.** The database and the stash file together are every key, `krbtgt`'s
  included. MIT advises a KDC on dedicated, secured hardware with limited access (MIT, Installing KDCs).
- **Pre-authentication for every principal.** Without it, anyone who names alice gets a reply locked with
  her password-made key to guess against offline (RFC 4120 §1.6, §3.1). `+preauth` in
  `default_principal_flags` covers every principal created after it, not ones created before.
- **Separate administrator principals.** alice's everyday TGT can't change the realm; `alice/admin`,
  with its own password, can. Keep `kadm5.acl` to the principals that need it, and leave out `e`
  (extract keys) unless someone needs it.
- **Passwords off the command line.** `-P` and `-pw` are for scripts; MIT warns both can show in the
  process list. Interactively, let the tools prompt.
- **Short tickets, renewable.** A 10-hour TGT renewable for a week limits a stolen ticket to its next
  expiry, and renewing a ticket is a chance for the KDC to refuse one (RFC 4120 §2.3).

## Further consideration

1. kinit told carol's name apart from a wrong password. What could someone on the network learn by
   trying many names, and what would you look for in `journalctl -u krb5-kdc` to notice it?
2. `+preauth` applies only to principals created after it. How would you find principals in an older
   realm that don't require pre-authentication, and turn it on for them (`modprinc +requires_preauth`)?
3. Harbor has one KDC. What stops working, and what keeps working until tickets expire, if `kdc1` is
   down? MIT supports replica KDCs; what would one need from the primary?

## Reference

- [MIT Kerberos: kdc.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kdc_conf.html)
- [MIT Kerberos: krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html)
- [MIT Kerberos: kadm5.acl](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kadm5_acl.html)
- [MIT Kerberos: kdb5_util](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kdb5_util.html)
- [MIT Kerberos: kadmin and kadmin.local](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html)
- [MIT Kerberos: Installing KDCs](https://web.mit.edu/kerberos/krb5-latest/doc/admin/install_kdc.html)
- [MIT Kerberos](https://web.mit.edu/kerberos/): the MIT Kerberos team's releases (Introduction)
- [Kerberos authentication overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/security/kerberos/kerberos-authentication-overview): the KDC on every Windows Server domain controller (Introduction)
- [MIT Kerberos: kinit](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kinit.html)
- [MIT Kerberos: klist](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html)
- [MIT Kerberos: defaults (ports)](https://web.mit.edu/kerberos/krb5-latest/doc/mitK5defaults.html)
- [RFC 4120: The Kerberos Network Authentication Service (V5)](https://www.rfc-editor.org/rfc/rfc4120.html) — §1.1 (Introduction), §1.2, §1.6, §2.3, §3.1, §3.1.3, §5.2.7.2, §7.2, §7.5.9
- [MIT Kerberos: Account lockout](https://web.mit.edu/kerberos/krb5-latest/doc/admin/lockout.html): lockout requires pre-authentication and is not replicated by kprop
