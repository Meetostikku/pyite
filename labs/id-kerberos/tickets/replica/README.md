# A second KDC

## Introduction

**What this lab is about.** `krb-primer` tells Kerberos's story, and the `krb-tickets` labs so far built
Harbor's realm on one server. Harbor has one Key Distribution Center (KDC). When `kdc1` is down, nobody can get a ticket-granting ticket
(TGT) in the morning, and nobody can get a ticket for a server they haven't used yet. Kerberos from the
Massachusetts Institute of Technology (MIT) answers that with **replica KDCs**: copies of the primary's
database, each with a KDC of its own, that clients try when the primary doesn't answer (MIT, Installing
KDCs).

**How replicas stay in step.** MIT's replication runs one way: the primary KDC holds the writable copy of
the realm's database and takes every change, and each replica's copy is replaced from it (MIT, Installing
KDCs). So with the primary down, tickets keep coming and changes wait; Concepts shows the pieces.

**Where this lab fits.** This is the sixth of the seven `krb-tickets` labs in the Kerberos module,
`id-kerberos`, after `krb-tickets-keys`. Next, `krb-tickets-crossrealm` connects Harbor's realm to a
partner's.

## Before you start

- `krb-tickets-keys`, and every lab of the series before it: the realm `HARBOR.TEST` on `kdc1`, host keys
  made with `kadmin` and written to a keytab with `ktadd`, AES-only hosts, and the service account
  `svc-report` from `krb-tickets-web`. This lab starts with all of that in place.
- `krb-tickets-realm`: the database, the master key and its stash file. Today the same database gets a
  second home.

## Scenario

Today `kdc2` becomes Harbor's replica. You give both KDCs host keys, set up the receiving side on
`kdc2`, send it the database, tell every client about it, and then take `kdc1` down to see what still works.

| Node | Role today |
|---|---|
| `kdc1` | the primary KDC for `HARBOR.TEST`, and `kadmind`, where every change is made |
| `kdc2` | a new machine at 10.30.0.12: MIT's KDC and `kpropd` installed, no database yet |
| `kdc3` | the partner company's machine, idle until `krb-tickets-crossrealm` |
| `ws1`, `srv1`, `web1` | the office's Kerberos clients; each gets a second `kdc =` line |
| `ns1` | the office's Domain Name System (DNS) server: `kdc2.harbor.test` is already in its zones |

**Lab credentials** (lab-local test values): the master key `Master-2026`; alice `Alice-2026`, the
administrator principal `alice/admin` `Admin-2026`; carol, new today, `Carol-Harbor-2027`.

> **What's real here.** MIT Kerberos 1.21.3 from Debian 13's own packages, with `kpropd` from Debian's
> `krb5-kpropd`, configured as on any Debian KDC pair. Only the network is small: one switch, two KDCs.

## Concepts for this lab

### Primary and replica

MIT's replication is one way: "The primary KDC contains the writable copy of the realm database". All
changes — a new principal, a password change, a new key — go to the primary's `kadmind`; a
replica's database is a copy that is replaced as a whole each time the primary sends it (MIT, Installing
KDCs). The replica runs `krb5kdc` and answers Authentication Service (AS) and Ticket-Granting Service
(TGS) requests from its copy. It runs no `kadmind`, so with the primary down, tickets keep coming
and changes wait.

Sending the primary's database to a replica is called **propagation**. Six pieces carry the database safely
from kdc1 to kdc2:

| Piece | Where | Does (MIT docs) |
|---|---|---|
| host keys | `host/kdc1.harbor.test`, `host/kdc2.harbor.test`, in each KDC's `/etc/krb5.keytab` | mutual authentication between the two KDCs when the database is sent |
| `kdb5_util dump` | on `kdc1` | writes the whole database to a file; the keys in it stay locked with the master key |
| `kprop` | on `kdc1` | sends that file to `kpropd`, signed in as `host/kdc1` |
| `kpropd` | on `kdc2`, Transmission Control Protocol (TCP) port 754 | receives the file and loads it as the replica's database |
| `kpropd.acl` | `/etc/krb5kdc/kpropd.acl` on `kdc2` | the host principals allowed to send it a database, one per line |
| the stash file | `/etc/krb5kdc/stash` on `kdc2` | the master key, so the replica's KDC can open the copy |

MIT's own propagation is run "regularly (usually by a cron job)" (MIT, Realm configuration decisions).
A full dump replaces the replica's whole copy each run, so a new user or changed password reaches the
replica only at the next run.
MIT also has incremental propagation (iprop), where replicas poll the primary using dedicated kiprop
service principals to pull updates as they happen instead of shipping the whole database (MIT, Database
administration); this lab uses the full dump, which is also what iprop falls back to if a replica falls
too far behind.

### Which KDC a client asks

A client reads the `kdc =` lines of its realm in `krb5.conf` and tries them in order (MIT, Installing
KDCs, the client `krb5.conf`). Harbor's clients name only `kdc1` today. With a second line for `kdc2`, a
client that gets no answer from `kdc1` asks `kdc2`. `admin_server` stays `kdc1`: only the primary takes changes.

## Part 1 — A host key for each KDC

### The idea

`kprop` and `kpropd` don't trust each other by address. `kprop` on `kdc1` signs in to `kpropd` on `kdc2`
with Kerberos itself, as `host/kdc1.harbor.test`, and asks for a ticket to `host/kdc2.harbor.test`. Each KDC
therefore needs a host principal and its key in its own keytab: "These keys are used for mutual
authentication when propagating the database dump" (MIT, Installing KDCs). You make each key on the machine
that keeps it, as in `krb-tickets-ssh`.

```show
title: "Host keys for kdc1 and kdc2"
text: "Step through the two host principals and the keytabs they go into."
simplifies: "Each row stands for two keys, aes256 and aes128, with the same kvno."
scene:
  type: table
  from: "krb-tickets-replica, MIT Kerberos 1.21.3: kadmin.local on kdc1, kadmin -p alice/admin on kdc2"
tables:
  "kdc1 database":
    columns: [principal, made on, keytab]
    rows: []
simulate:
  - caption: "On kdc1, kadmin.local makes host/kdc1.harbor.test with a random key and ktadd writes it into kdc1's /etc/krb5.keytab."
    tables: {"kdc1 database": {set: [["host/kdc1.harbor.test", kdc1, "kdc1:/etc/krb5.keytab"]]}}
  - caption: "On kdc2 there is no database yet, so kadmin.local can't run there. kadmin -p alice/admin talks to kadmind on kdc1, as srv1 did."
    tables: {"kdc1 database": {set: [["host/kdc2.harbor.test", "kdc2, through kadmind", "kdc2:/etc/krb5.keytab"]]}}
    mark: {"kdc1 database": {"host/kdc2.harbor.test": ok}}
  - caption: "Outcome: each KDC can prove who it is to the other. kprop will sign in as host/kdc1 and ask for a ticket to host/kdc2."
```

**Predict.** `kdc2` has no database of its own yet. Where does `kadmin` on `kdc2` write the new principal?

**Task 1.** On `kdc1`, make its host key. On `kdc2`, make its own, through `kadmind`, and keep the keytab
for root alone:

```bash on:kdc1
kadmin.local -q "addprinc -randkey host/kdc1.harbor.test"
kadmin.local -q "ktadd -k /etc/krb5.keytab host/kdc1.harbor.test"
chmod 600 /etc/krb5.keytab
klist -k /etc/krb5.keytab
```

```bash on:kdc2
kadmin -p alice/admin -q "addprinc -randkey host/kdc2.harbor.test"
kadmin -p alice/admin -q "ktadd -k /etc/krb5.keytab host/kdc2.harbor.test"
chmod 600 /etc/krb5.keytab
klist -k /etc/krb5.keytab
```

- Each `kadmin` asks for alice/admin's password, `Admin-2026`. `kadmin.local` on `kdc1` asks for none: it
  opens the database file directly.

### What happened

On `kdc1`:

```text
Keytab name: FILE:/etc/krb5.keytab
KVNO Principal
---- --------------------------------------------------------------------------
   2 host/kdc1.harbor.test@HARBOR.TEST
   2 host/kdc1.harbor.test@HARBOR.TEST
```

On `kdc2`, the same with its own name, and the file is root's alone:

```text
Keytab name: FILE:/etc/krb5.keytab
KVNO Principal
---- --------------------------------------------------------------------------
   2 host/kdc2.harbor.test@HARBOR.TEST
   2 host/kdc2.harbor.test@HARBOR.TEST
-rw------- 1 root root 170 Dec 26 00:22 /etc/krb5.keytab
```

Two lines each, one per encryption type (enctype), with key version number (kvno) 2 because `ktadd`
randomizes the key as it writes it. `kdc2`'s principal lives in `kdc1`'s database, like every other: `kdc2`
has no database of its own yet.

```quiz
question: "Why does kdc2 need a key of its own before it can receive the database?"
choices:
  - text: "kprop and kpropd authenticate each other with Kerberos, as host/kdc1 and host/kdc2"
    correct: true
    why: "MIT: the host keys are used for mutual authentication when the dump is propagated."
  - text: "The database is encrypted with kdc2's host key on the way"
    why: "The keys in a dump stay locked with the master key; the host keys prove who is sending and who is receiving."
  - text: "kdc2 uses its host key as its master key"
    why: "The master key comes from Master-2026, in the stash file; host keys are ordinary principals' keys."
```

## Part 2 — kpropd on kdc2

### The idea

`kdc2` must listen for the database and accept it only from the primary. Debian runs `kpropd` as the
service `krb5-kpropd`, on TCP 754, MIT's `krb5_prop` port (MIT, Installing KDCs). `kpropd` reads the
principals it accepts from `kpropd.acl` in the KDC's state folder, `/etc/krb5kdc` on Debian. `kdc2` also
needs the same `kdc.conf` as `kdc1`: the copy must be read with the same realm settings.

```show
title: "kdc2 gets ready to receive"
text: "Step through kdc2's settings and the kpropd service."
simplifies: "Only the files and port this lab checks are shown."
scene:
  type: table
  from: "krb-tickets-replica, kdc2: /etc/krb5kdc and ss -lntp"
tables:
  "kdc2":
    columns: [piece, state]
    rows:
      - [/etc/krb5kdc/kdc.conf, "Debian's sample"]
      - [/etc/krb5kdc/kpropd.acl, missing]
      - [krb5-kpropd, disabled]
simulate:
  - caption: "Before: Debian's sample kdc.conf, no access list, kpropd off."
    mark: {"kdc2": {krb5-kpropd: bad}}
  - caption: "The same kdc.conf as kdc1's, and a kpropd.acl that names both KDCs' host principals."
    tables: {"kdc2": {set: [[/etc/krb5kdc/kdc.conf, "HARBOR.TEST, as on kdc1"], [/etc/krb5kdc/kpropd.acl, "host/kdc1, host/kdc2"]]}}
  - caption: "systemctl enable --now krb5-kpropd: kpropd listens on TCP 754."
    tables: {"kdc2": {set: [[krb5-kpropd, "running: 754 TCP"]]}}
    mark: {"kdc2": {krb5-kpropd: ok}}
  - caption: "Outcome: kdc2 will take a database only from the two principals in the list, host/kdc1 and host/kdc2."
```

**Predict.** MIT's own example lists every KDC's host principal in `kpropd.acl`, not only the primary's.
Why might `host/kdc2` belong there too?

**Task 2.** On `kdc2`, write the realm's `kdc.conf` (the same as `kdc1`'s), the access list, and start
`kpropd`:

```bash on:kdc2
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
printf 'host/kdc1.harbor.test@HARBOR.TEST\nhost/kdc2.harbor.test@HARBOR.TEST\n' > /etc/krb5kdc/kpropd.acl
systemctl enable --now krb5-kpropd
ss -lntp | grep 754
```

- `kpropd.acl` holds one principal per line (MIT, Installing KDCs).

### What happened

```text
LISTEN 0      5                  *:754              *:*    users:(("kpropd",pid=1417,fd=3))
```

`kpropd` listens on every address, port 754. Its status, from `systemctl status krb5-kpropd`:

```text
● krb5-kpropd.service - Kerberos 5 slave KDC update server
     Loaded: loaded (/usr/lib/systemd/system/krb5-kpropd.service; enabled; preset: enabled)
     Active: active (running) since Sat 2026-12-26 00:27:27 UTC; 3min 47s ago
```

Debian's unit still uses MIT's older word for a replica. Its `ExecStart` is `kpropd -D`: with `-D`, kpropd
"will not detach itself from the current job" (MIT kpropd docs), which suits systemd.

```quiz
question: "Someone on the LAN runs their own kprop against kdc2. What stops them replacing Harbor's database?"
choices:
  - text: "kpropd accepts a database only from a principal in kpropd.acl, proved with Kerberos"
    correct: true
    why: "Without host/kdc1's key, a sender can't sign in as host/kdc1."
  - text: "Port 754 is open only to kdc1's address"
    why: "Nothing here filters by address; the check is the principal in kpropd.acl."
  - text: "Nothing: kpropd loads whatever it is sent"
    why: "That is what the access list and the mutual authentication are for."
```

## Part 3 — Sending the database

### The idea

On `kdc1`, `kdb5_util dump` writes the database to a file, and `kprop -f` sends it to `kdc2`, where
`kpropd` loads it (MIT, Installing KDCs). The keys in the dump stay locked with the master key, so `kdc2`
needs the master key too, in its own stash file, before its KDC can read them. Then `kdc2` starts
`krb5kdc`.

```show
title: "kdb5_util dump, kprop, kpropd"
text: "Step through one propagation from kdc1 to kdc2."
simplifies: "The Kerberos sign-in between kprop and kpropd is drawn as one exchange."
scene:
  type: ladder
  from: "krb-tickets-replica, MIT Kerberos 1.21.3: kdb5_util dump and kprop on kdc1, kpropd on kdc2"
  parties: [{kdc1: "kprop (kdc1)"}, {kdc2: "kpropd (kdc2)"}]
simulate:
  - caption: "kdb5_util dump writes every principal, with its keys still locked by the master key, to /var/lib/krb5kdc/replica_datatrans."
    mark: {kdc1: "dump written"}
  - caption: "kprop gets a ticket for host/kdc2.harbor.test as host/kdc1.harbor.test, and connects to TCP 754."
    send: [{from: kdc1, to: kdc2, label: "AP-REQ: host/kdc1 for host/kdc2"}, {from: kdc2, to: kdc1, label: "AP-REP: in kpropd.acl"}]
  - caption: "kprop sends the dump, protected with the session key, and kpropd loads it as kdc2's database."
    send: [{from: kdc1, to: kdc2, label: "the database dump"}, {from: kdc2, to: kdc1, label: "SUCCEEDED"}]
    mark: {kdc2: "database loaded"}
  - caption: "kdc2 makes its stash file from Master-2026 and starts krb5kdc. It now answers for HARBOR.TEST from its copy."
    mark: {kdc2: "KDC running"}
```

**Predict.** After `kprop`, will `kadmin.local -q listprincs` on `kdc2` list `host/kdc2.harbor.test`, the
principal you made from `kdc2` itself in Part 1?

**Task 3.** On `kdc1`, dump the database and send it. Then, on `kdc2`, stash the master key, start the KDC,
and read the copy:

```bash on:kdc1
kdb5_util dump /var/lib/krb5kdc/replica_datatrans
kprop -f /var/lib/krb5kdc/replica_datatrans kdc2.harbor.test
```

```bash on:kdc2
kdb5_util stash
systemctl enable --now krb5-kdc
kadmin.local -q listprincs
ss -lnup | grep ':88 '
```

- `kdb5_util stash` asks for the master password, `Master-2026`. The lab's solution script passes it with
  `-P`, which MIT warns can show in the process list.
- The `-f` of `kprop` names the dump file; the last argument is the replica (MIT kprop docs).

### What happened

On `kdc1`, the dump and the propagation:

```text
Database propagation to kdc2.harbor.test: SUCCEEDED
```

`ls -l /var/lib/krb5kdc/` on `kdc1` now has `replica_datatrans` and `replica_datatrans.dump_ok` next to the
database. On `kdc2`, `kpropd` received the dump as `from_master`, its default name for it (MIT kpropd docs),
and loaded it:

```text
-rw------- 1 root root  6842 Dec 26 00:31 from_master
-rw------- 1 root root 16384 Dec 26 00:31 principal
-rw------- 1 root root  8192 Dec 26 00:31 principal.kadm5
-rw------- 1 root root     0 Dec 26 00:31 principal.kadm5.lock
-rw------- 1 root root     0 Dec 26 00:31 principal.ok
```

Then `kdb5_util stash` and the KDC:

```text
Using existing stashed keys to update stash file.
-rw------- 1 root root 76 Dec 26 00:33 /etc/krb5kdc/stash
```

`listprincs` on `kdc2`, from its copy:

```text
HTTP/web1.harbor.test@HARBOR.TEST
K/M@HARBOR.TEST
alice/admin@HARBOR.TEST
alice@HARBOR.TEST
bob@HARBOR.TEST
host/files.harbor.test@HARBOR.TEST
host/kdc1.harbor.test@HARBOR.TEST
host/kdc2.harbor.test@HARBOR.TEST
host/srv1.harbor.test@HARBOR.TEST
kadmin/admin@HARBOR.TEST
kadmin/changepw@HARBOR.TEST
kadmin/history@HARBOR.TEST
krbtgt/HARBOR.TEST@HARBOR.TEST
svc-report@HARBOR.TEST
```

Every principal of the series is there, `host/kdc2` and `svc-report` included, and `krb5kdc` listens on
User Datagram Protocol (UDP) port 88. On `kdc1`, the journal shows the ticket `kprop` asked for, from
`kdc1`'s own address (the list of enctypes cut):

```text
Dec 26 00:31:58 kdc1 krb5kdc[5210]: AS_REQ (4 etypes {...}) 10.30.0.11: ISSUE: authtime 1798245118, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, host/kdc1.harbor.test@HARBOR.TEST for host/kdc2.harbor.test@HARBOR.TEST
```

```quiz
question: "kdc2 has the database. Where must an administrator add a new principal?"
choices:
  - text: "On kdc1, through kadmind; kdc2 gets it at the next propagation"
    correct: true
    why: "The replica's copy is replaced as a whole each time; a change made only there would be lost."
  - text: "On either KDC; they share changes as they happen"
    why: "That is incremental propagation, which this realm doesn't run, and even then changes go to the primary."
  - text: "On kdc2, because it is newer"
    why: "kdc2 runs no kadmind. All changes go to the primary."
```

## Part 4 — kdc1 goes down

### The idea

A replica helps only if clients know it is there. Each Kerberos host gets a second `kdc =` line, after
`kdc1`'s. Then `kdc1` goes down for maintenance, both its KDC and `kadmind`. alice's `kinit` gets no answer
from `kdc1` and asks `kdc2`, which issues her TGT from its copy. A change, though, goes to `admin_server`,
which is still `kdc1`, and has nowhere to go.

```show
title: "kinit alice with kdc1 down"
text: "Step through a client that falls back to the second kdc line."
simplifies: "Pre-authentication is drawn as one exchange."
scene:
  type: ladder
  from: "krb-tickets-replica, MIT Kerberos 1.21.3: kinit and kadmin on ws1, kdc1 stopped"
  parties: [{ws1: "ws1 (alice)"}, {kdc1: "kdc1 (down)"}, {kdc2: "kdc2 (replica)"}]
simulate:
  - caption: "kinit tries the first kdc line, kdc1. Nothing listens on port 88 there now."
    send: [{from: ws1, to: kdc1, label: "AS-REQ alice"}]
    mark: {kdc1: "no KDC"}
  - caption: "It moves to the next line, kdc2, which knows alice from the copy: pre-authentication, then her TGT."
    send: [{from: ws1, to: kdc2, label: "AS-REQ alice + PA-ENC-TIMESTAMP"}, {from: kdc2, to: ws1, label: "AS-REP: TGT"}]
    mark: {kdc2: "ISSUE"}
  - caption: "kadmin -p alice/admin needs kadmind, on the admin_server: kdc1. No answer, no change."
    send: [{from: ws1, to: kdc1, label: "kadmin: connect TCP 749"}]
    mark: {ws1: "no admin server"}
  - caption: "Outcome: sign-ins keep working on the copy; changes wait for the primary."
```

**Predict.** With `kdc1` down, will `kinit alice` be slower, and why?

**Task 4.** Give every Kerberos host the second line, on `kdc1`, `kdc2`, `srv1`, `web1` and `ws1`. Then stop
`kdc1`'s services, and on `ws1`, as alice, get a TGT and try a change:

```bash on:ws1
sed -i 's/^\( *\)kdc = kdc1.harbor.test$/&\n\1kdc = kdc2.harbor.test/' /etc/krb5.conf
grep -A3 'HARBOR.TEST = {' /etc/krb5.conf
```

Run the same `sed` on `kdc1`, `kdc2`, `srv1` and `web1`. Then:

```bash on:kdc1
systemctl stop krb5-kdc krb5-admin-server
```

```bash on:ws1
su - alice -c 'kdestroy; kinit alice; klist'
kadmin -p alice/admin -q "getprinc alice"
```

```bash on:kdc2
journalctl -u krb5-kdc --since '-5 min' | grep alice
```

- The `sed` adds a line `kdc = kdc2.harbor.test` after the `kdc1` line, with the same indent.
- `kinit` asks for `Alice-2026`, `kadmin` for `Admin-2026`.

### What happened

The `HARBOR.TEST` block on `ws1` after the `sed`:

```text
    HARBOR.TEST = {
        kdc = kdc1.harbor.test
        kdc = kdc2.harbor.test
        admin_server = kdc1.harbor.test
```

With `kdc1` stopped, alice's `kinit` worked, and in a test run it took a tenth of a second: `kdc1`'s
container was up with no KDC on port 88, and `kinit` went on to `kdc2` with no wait you could notice.

```text
Valid starting     Expires            Service principal
12/26/26 00:39:55  12/26/26 10:39:55  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/27/26 00:39:55
```

`kadmin` did not:

```text
Authenticating as principal alice/admin with password.
Password for alice/admin@HARBOR.TEST: 
kadmin: Communication failure with server while initializing kadmin interface
```

`kdc2`'s journal shows why that is not the KDC's fault. It issued alice/admin the ticket `kadmin` asked for,
for the service `kadmin/admin`; `kadmind` itself, on `kdc1`, was the part missing (enctypes cut):

```text
Dec 26 00:40:33 kdc2 krb5kdc[2277]: AS_REQ (4 etypes {...}) 10.30.0.31: ISSUE: authtime 1798245633, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, alice/admin@HARBOR.TEST for kadmin/admin@HARBOR.TEST
```

In the same run, `kpasswd` got a ticket for `kadmin/changepw` from `kdc2` the same way: a password change
needs `kadmind` too.

```quiz
question: "kdc1 is down. alice already holds a TGT and a ticket for srv1. Which of these still works?"
choices:
  - text: "All of them: her SSH to srv1, new service tickets from kdc2, and a fresh kinit through kdc2"
    correct: true
    why: "The AP exchange needs no KDC, and kdc2 answers AS and TGS requests from its copy."
  - text: "Only the SSH sign-in, with the ticket she already has"
    why: "That works, but kdc2 also issues new tickets now that the clients know it."
  - text: "A password change with kpasswd"
    why: "Password changes go to kadmind on the admin server, kdc1, which is down."
```

## Part 5 — kdc1 returns: changes, then propagation

### The idea

When `kdc1` is back, a change made there doesn't reach `kdc2` by itself: the replica is as current as the
last `kprop`. Harbor hires carol. You add her on `kdc1`, see that `kdc2` doesn't know her yet, and propagate
again. Real realms run this from cron, often enough that a new user or a new password reaches every KDC
before anyone asks for it (MIT, Realm configuration decisions).

```show
title: "carol on kdc1, then on kdc2"
text: "Step through a change on the primary and the propagation that carries it."
simplifies: "Only carol's row is shown; every other principal is the same on both KDCs."
scene:
  type: table
  from: "krb-tickets-replica, kadmin.local getprinc carol on kdc1 and kdc2"
tables:
  "carol@HARBOR.TEST":
    columns: [KDC, has carol]
    rows:
      - [kdc1, "no"]
      - [kdc2, "no"]
simulate:
  - caption: "kdc1's services start again. addprinc carol on kdc1 adds her to the primary's database."
    tables: {"carol@HARBOR.TEST": {set: [[kdc1, "yes"]]}}
    mark: {"carol@HARBOR.TEST": {kdc1: ok, kdc2: warn}}
  - caption: "kdc2 still has the copy from Part 3: no carol. A client that asks kdc2 for her gets 'not found'."
  - caption: "kdb5_util dump and kprop once more: the whole database again, carol in it."
    tables: {"carol@HARBOR.TEST": {set: [[kdc2, "yes"]]}}
    mark: {"carol@HARBOR.TEST": {kdc2: ok}}
  - caption: "Outcome: a replica is only as current as its last propagation; cron decides how stale it can get."
```

**Predict.** Account lockout counts each KDC's failed attempts. Does `kprop` carry bob's failure count from
`kdc1` to `kdc2`?

**Task 5.** On `kdc1`, start the services, add carol (her password is `Carol-Harbor-2027`), and look for her
on both KDCs. Then propagate again and look once more:

```bash on:kdc1
systemctl start krb5-kdc krb5-admin-server
kadmin.local -q "addprinc carol"
```

```bash on:kdc2
kadmin.local -q "getprinc carol"
```

```bash on:kdc1
kdb5_util dump /var/lib/krb5kdc/replica_datatrans
kprop -f /var/lib/krb5kdc/replica_datatrans kdc2.harbor.test
```

```bash on:kdc2
kadmin.local -q "getprinc carol" | head -3
```

### What happened

On `kdc1`:

```text
No policy specified for carol@HARBOR.TEST; defaulting to no policy
Principal "carol@HARBOR.TEST" created.
```

On `kdc2`, before the second `kprop`:

```text
get_principal: Principal does not exist while retrieving "carol@HARBOR.TEST".
```

In the same test run, `kinit carol` on `ws1` worked all the same: `kdc1`, the first `kdc =` line, was back
and answered. After `Database propagation to kdc2.harbor.test: SUCCEEDED`, `kdc2` knows her:

```text
Principal: carol@HARBOR.TEST
Expiration date: [never]
```

carol has no policy: only alice and bob were given `people` in `krb-tickets-realm`. `addprinc` doesn't pick
one unless a policy named `default` exists (MIT kadmin docs, `add_principal`).

```quiz
question: "Harbor propagates every 10 minutes. bob changes his password at 09:01 on kdc1, and kdc1 fails at 09:05. Which password does kdc2 accept?"
choices:
  - text: "His old one, until kdc1 is back and propagates again"
    correct: true
    why: "kdc2's copy is from the last propagation, before 09:01."
  - text: "His new one: kpasswd tells every KDC"
    why: "kpasswd talks to kadmind on the primary only."
  - text: "Neither: kdc2 refuses everyone while kdc1 is down"
    why: "kdc2 answers from its copy; that is what it is for."
```

## Summary

- Replication in MIT Kerberos goes one way. The primary holds the only writable copy of the database, and
  a replica answers ticket requests from a copy of it.
- The two KDCs prove themselves to each other with host keys, and the replica accepts a database only from
  the principals on its access list.
- The keys in the copy stay locked with the master key, so the replica needs the master key in its own
  stash file.
- You built a replica on kdc2, sent it the database, and told every client about it. With kdc1 stopped,
  alice still got a TGT, from kdc2.
- Tickets kept coming with the primary down, and changes did not: a new password or a new principal needs
  the admin service on the primary.
- A full copy is only as current as the last propagation. carol existed on kdc1 and was unknown on kdc2
  until the database was sent again.
- A replica holds every key in the realm, so it needs the same protection as the primary.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Primary KDC | the KDC with the writable copy of the realm's database, where every change is made | Primary and replica |
| Replica KDC | a KDC that answers ticket requests from a copy of the primary's database | Primary and replica |
| Propagation | sending the primary's database to a replica | Primary and replica |
| Database dump | a file with the whole database in it, its keys still locked with the master key | Primary and replica |
| Incremental propagation (iprop) | replicas poll the primary for updates instead of receiving the whole database each time | Primary and replica |
| Propagation access list | the file on the replica that names the host principals allowed to send it a database | Part 2 — kpropd on kdc2 |
| Stash file | the master key on disk, which lets the replica's KDC open its copy | Primary and replica |
| Admin server | the one KDC a client sends changes to, here the primary | Which KDC a client asks |

## Verify

```console
labctl check krb-tickets-replica
```

## Security lens

- **A replica is a KDC.** `kdc2` holds every key in the realm, locked with the master key that its stash
  file also holds. Protect it exactly as the primary (MIT, Installing KDCs).
- **Propagation is authenticated.** `kpropd` accepts a database only from the host principals in
  `kpropd.acl`, proved with their keys. Keep that list to the KDCs themselves.
- **Lockout is per KDC.** MIT doesn't replicate lockout state, so a guesser who can reach every KDC gets
  `maxfailure` tries at each (MIT, Account lockout).
- **Changes wait for the primary.** With `kdc1` down, nobody can change a password or disable an account.
  Plan how fast you bring the primary back, and how often you propagate.

## Further consideration

1. Harbor runs `kprop` from cron every 10 minutes. What could go wrong for a new employee in their first
   ten minutes, and how would incremental propagation change that?
2. `kdc2` is listed second in every `krb5.conf`. What would it mean for `kdc1`'s load, and for a client
   when `kdc1` is slow but not down, to list them the other way round on half the clients?
3. The DNS zone has `_kerberos._udp` and `_kerberos._tcp` Service records (SRV) for `kdc1` only. What would a client
   with `dns_lookup_kdc = true` need from them to find `kdc2`?

## Reference

- [MIT Kerberos: Installing KDCs](https://web.mit.edu/kerberos/krb5-latest/doc/admin/install_kdc.html):
  host keys for the KDCs, `kpropd.acl`, `kdb5_util dump`, `kprop -f`, port 754, the clients' `kdc =` lines
- [MIT Kerberos: Database administration](https://web.mit.edu/kerberos/krb5-latest/doc/admin/database.html):
  incremental propagation
- [MIT Kerberos: Realm configuration decisions](https://web.mit.edu/kerberos/krb5-latest/doc/admin/realm_config.html):
  how often to propagate
- [MIT Kerberos: Account lockout](https://web.mit.edu/kerberos/krb5-latest/doc/admin/lockout.html): lockout
  state is not replicated
- [MIT Kerberos: kprop](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kprop.html),
  [kpropd](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kpropd.html),
  [kdb5_util](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kdb5_util.html)
- [MIT Kerberos: krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `kdc`, `admin_server`
