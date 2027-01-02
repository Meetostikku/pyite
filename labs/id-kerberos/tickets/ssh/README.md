# SSH with a ticket

## Introduction

**What this lab is about.** `krb-primer` tells where Kerberos came from, and `krb-tickets-realm` built the
realm `HARBOR.TEST` and gave alice a ticket-granting ticket (TGT). A ticket is only worth something once a
service accepts it. In `id-ldap`, signing in to `srv1` with Secure Shell (SSH) sent alice's password
across the network to `srv1` (`krb-primer`). Today `srv1` accepts her ticket instead, and never sees the
password.

**Where SSH's Kerberos sign-in came from.** SSH doesn't speak Kerberos directly. It speaks the Generic
Security Service Application Program Interface (GSS-API), an interface that is independent of the
mechanism underneath (Request for Comments (RFC) 2743, RFC 4121). RFC 4462, dated May 2006, defines the
SSH sign-in method that carries it, `gssapi-with-mic`. Its message integrity code (MIC) ties the sign-in
to one SSH connection, so a man-in-the-middle can't relay it to the real server (RFC 4462 §3.5); Concepts
explains how.

**Where this lab fits.** This is the second of the seven `krb-tickets` labs in the Kerberos module,
`id-kerberos`, after `krb-tickets-realm`. Next, `krb-tickets-web` does the same for a web server, with the
web's own way of asking for a ticket.

## Before you start

- `krb-tickets-realm`: the realm `HARBOR.TEST` on `kdc1`, with the principals `alice`, `bob` and
  `alice/admin`, every new principal required to pre-authenticate, and `kadm5.acl`, the list of who may
  change the realm's database, giving `*/admin` principals their rights. This lab starts with all of that in
  place.
- `krb-primer`, "Exchange 2" and "Exchange 3": the Ticket-Granting Service (TGS) exchange that gets a
  ticket for a service, and the client/server exchange that shows the ticket to it, with its two messages,
  the request KRB_AP_REQ and the reply KRB_AP_REP.
- From everyday use of Secure Shell (SSH): signing in to a server, and the difference between the client's
  settings and the server's. This lab explains each setting it changes.

## Scenario

alice has a ticket-granting ticket (TGT) on her workstation, and nothing yet accepts it. Today Harbor's
application server, `srv1`, joins the realm. You give it a key, turn on Kerberos sign-in in its SSH server,
and alice signs in from `ws1` without a password. Then you decide who may use which account: bob the shared
`ops` account, and alice's admin principal her own.

| Node | Role today |
|---|---|
| `kdc1` | the Key Distribution Center (KDC) for `HARBOR.TEST`, and `kadmind`, which takes changes over the network |
| `srv1` | the server alice signs in to, with OpenSSH's `sshd` |
| `ws1` | alice's workstation, with `kinit`, `klist` and `ssh` |
| `ns1` | the office's Domain Name System (DNS) server: Kerberos builds `srv1`'s service name from its DNS name |
| `kdc2` | a second KDC, idle until `krb-tickets-replica` |
| `kdc3` | the partner company's machine, idle until `krb-tickets-crossrealm` |

**Lab credentials** (lab-local test values): alice `Alice-2026`, bob `Harbor-Bob-2027` (since
`krb-tickets-realm` Part 5), the administrator principal `alice/admin` `Admin-2026`.

On `srv1`, alice, bob and `ops` have local accounts with no password (`*` in `/etc/shadow`): a ticket will
be the only way in.

## Concepts for this lab

### A host principal and its keytab

A service that accepts tickets needs a principal of its own, and the key that goes with it. For remote
login the service name is `host`, so `srv1`'s principal is `host/srv1.harbor.test@HARBOR.TEST`: the
service, then the host's full DNS name in lower case. The KDC seals every ticket for `srv1` with this
principal's key, and `srv1` opens them with its copy. (Sources: the Massachusetts Institute of Technology
(MIT) Kerberos docs on principal names; Request for Comments (RFC) 4120 §6.2.1.)

A person keeps a key in their head, as a password. A server has no person to type one, so it keeps its key
in a **keytab**, a file of long-term keys that MIT says is used most often to let server applications accept
authentications from clients ([MIT Kerberos, keytab](https://web.mit.edu/kerberos/krb5-latest/doc/basic/keytab_def.html)). The default file is
`/etc/krb5.keytab` ([MIT Kerberos defaults](https://web.mit.edu/kerberos/krb5-latest/doc/mitK5defaults.html)).
In this lab the key is random rather than a typed password, which also avoids the weak, guessable passwords
that RFC 4120 §1.6 warns about.

Whoever reads a keytab can open tickets meant for `srv1`, and pose as `srv1`. MIT calls a keytab "analogous
to a user's password" and says to make it readable only by root (MIT application servers docs).

Four commands and terms do all the keytab work in this lab:

| Word | Means here |
|---|---|
| `addprinc -randkey` | create a principal whose key is a random value, not one made from a password (MIT kadmin docs) |
| `ktadd` | write a principal's keys into a keytab; the keys are randomized as they are written, unless `-norandkey` (MIT kadmin docs) |
| key version number (kvno) | the version of a principal's key; the KDC writes it in every ticket so the server knows which key to use (RFC 4120 §5.3) |
| `klist -k` | read a keytab instead of a ticket cache (MIT keytab docs) |

### kadmin and kadmin.local

`kadmin.local` opens the KDC's database file, so it works only on `kdc1`. `kadmin` does the same work through
`kadmind`, over the network, as an administrator principal that signs in first (MIT kadmin docs). MIT
recommends running it on the host where the keytab is to live (MIT application servers docs), so the key is
never copied as a file.

### Kerberos inside SSH: gssapi-with-mic

SSH doesn't speak Kerberos directly. Instead, it speaks the Generic Security Service Application Program
Interface (GSS-API), a general interface that is independent of the underlying mechanism. One SSH method can
then work with Kerberos or with another mechanism (RFC 2743, RFC 4121). OpenSSH's settings and messages
write the same name without the hyphen, GSSAPI.

RFC 4462 defines the SSH sign-in method `gssapi-with-mic`. Each message in the exchange carries one piece of
the handshake:

| Message | From | Carries | RFC 4462 |
|---|---|---|---|
| `SSH_MSG_USERAUTH_REQUEST`, method `gssapi-with-mic` | client | the user name and the GSS-API mechanisms the client has | §3.2 |
| `SSH_MSG_USERAUTH_GSSAPI_RESPONSE` | server | the mechanism it picked: Kerberos | §3.3 |
| `SSH_MSG_USERAUTH_GSSAPI_TOKEN` | both | GSS-API tokens; for Kerberos, the first one holds the KRB_AP_REQ (RFC 4121 §4.1) | §3.4 |
| `SSH_MSG_USERAUTH_GSSAPI_MIC` | client | a message integrity code (MIC) over the SSH session identifier, the user name and the method | §3.5 |

The MIC is there to stop a man-in-the-middle attack. It is computed over the SSH session identifier, the user
name, the service name and the method name, with the GSS-API context, the shared state the two sides have
just set up. That ties the authentication to this one SSH connection. A man-in-the-middle who has convinced
a client of his authenticity then cannot relay user authentication messages between the real client and the
real server, and so cannot gain access to the real server (RFC 4462 §3.5).

The client names the server it wants as `host@` and the server's host name, and Kerberos turns that into
`host/srv1.harbor.test` (RFC 4462 §7.1).

### The settings on each side

Both OpenSSH's server and client leave GSS-API authentication off by default, so each side must be turned on
on purpose. The man pages don't say why it is off (sshd_config(5), ssh_config(5)).

The server also has a **strict acceptor check**. The acceptor is the side that accepts the sign-in, here
the SSH server. The check defaults to yes, which makes the client authenticate against the host service on the
server's current host name. If you set it to no, the client may authenticate against any service key in the
machine's default keytab, a facility the man page describes as there to assist with multi-homed machines,
those with more than one network address.

Here are the four settings that govern this lab:

| Side | Setting | Default | Means |
|---|---|---|---|
| `srv1`, `sshd_config(5)` | `GSSAPIAuthentication` | no | accept GSS-API user sign-in |
| | `GSSAPICleanupCredentials` | yes | destroy the user's ticket cache on the server when they log out |
| | `GSSAPIStrictAcceptorCheck` | yes | the client must authenticate against the host service on the server's current host name |
| `ws1`, `ssh_config(5)` | `GSSAPIAuthentication` | no | try GSS-API sign-in when the server offers it |

sshd and ssh each use the first value they find for a keyword. For ssh the order is the command line, then
`~/.ssh/config`, then `/etc/ssh/ssh_config` (sshd_config(5), ssh_config(5)).

## Part 1 — srv1 gets a key of its own

### The idea

Before `srv1` can open a ticket, two things must exist: the principal `host/srv1.harbor.test` in the
KDC's database, and the same key in `srv1`'s keytab. One `kadmin` session on `srv1` does both. alice
signs in to `kadmind` as `alice/admin`, the principal `krb-tickets-realm` gave administrator rights,
creates the principal with a random key, and then writes its keys into `/etc/krb5.keytab` with `ktadd`.

```show
title: "kadmin on srv1 makes srv1's key"
text: "Step through addprinc and ktadd, run on srv1 against kadmind on kdc1."
simplifies: "kadmin's sign-in to kadmind is drawn as one message, and kadmin's protocol messages are named by the command that sends them."
scene:
  type: ladder
  from: "krb-tickets-ssh, MIT kadmin on srv1 and kadmind on kdc1, as alice/admin"
  parties: [{srv1: "kadmin (srv1)"}, {kdc1: "kadmind (kdc1)"}]
simulate:
  - caption: "kadmin -p alice/admin asks for her administrator password and signs in to kadmind with it: Authenticating as principal alice/admin with password."
    send: [{from: srv1, to: kdc1, label: "sign in as alice/admin"}, {from: kdc1, to: srv1, label: "ok: */admin has rights"}]
  - caption: "addprinc -randkey: kadmind creates host/srv1.harbor.test with a random key. No password exists for it, and nobody ever types one."
    send: [{from: srv1, to: kdc1, label: "addprinc -randkey host/srv1.harbor.test"}]
    mark: {kdc1: "host/srv1, first key"}
  - caption: "ktadd: kadmind randomizes the principal's keys again, one per encryption type the realm supports, and sends them back. The key version number goes up to 2."
    send: [{from: srv1, to: kdc1, label: "ktadd host/srv1.harbor.test"},
           {from: kdc1, to: srv1, label: "keys, kvno 2",
            pdu: {proto: "kadmin ktadd reply", principal: "host/srv1.harbor.test", kvno: "2", enctypes: "aes256, aes128 (cts-hmac-sha1-96)"}, tag: [kvno]}]
    mark: {kdc1: "host/srv1, kvno 2"}
  - caption: "kadmin writes the two keys into /etc/krb5.keytab on srv1. The KDC and srv1 now hold the same key, version 2."
    mark: {srv1: "keytab, kvno 2"}
  - caption: "Outcome: tickets for host/srv1 will be sealed with a key that srv1 holds and nobody knows by heart. The keytab is now the secret to guard."
```

First, look at what `srv1` has now:

```bash on:srv1
ls -l /etc/krb5.keytab
```

```text
ls: cannot access '/etc/krb5.keytab': No such file or directory
```

No keytab: `srv1` has no key, so it could not open a ticket even if it were sent one.

**Predict.** `addprinc` makes the principal's first key, and `ktadd` randomizes the keys as it writes
them. Which key version number will `klist -k` show?

**Task 1.** On `srv1`, create the host principal with a random key and write its keys into the keytab,
as `alice/admin`. Each `kadmin` command asks for alice/admin's password, `Admin-2026`. Then keep the
keytab for root alone, and read it:

```bash on:srv1
kadmin -p alice/admin -q "addprinc -randkey host/srv1.harbor.test"
kadmin -p alice/admin -q "ktadd -k /etc/krb5.keytab host/srv1.harbor.test"
chmod 600 /etc/krb5.keytab
klist -k -t -e /etc/krb5.keytab
ls -l /etc/krb5.keytab
kadmin -p alice/admin -q "getprinc host/srv1.harbor.test"
```

- `kadmin`, not `kadmin.local`: there is no database on `srv1` to open.
- `-q` runs one command and exits; without it, `kadmin` gives you its own `kadmin:` prompt.
- The lab's solution script passes the password with `-w`, so it can run without a person. Typed at a
  prompt, the password stays out of your shell history and out of the process list.
- `klist -k` reads a keytab; `-t` adds each entry's time stamp and `-e` its encryption type (MIT klist docs).

### What happened

```text
Keytab name: FILE:/etc/krb5.keytab
KVNO Timestamp         Principal
---- ----------------- --------------------------------------------------------
   2 12/24/26 01:06:43 host/srv1.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   2 12/24/26 01:06:43 host/srv1.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
-rw------- 1 root root 170 Dec 24 01:06 /etc/krb5.keytab
```

…and the principal, as `kdc1` holds it:

```text
Authenticating as principal alice/admin with password.
Principal: host/srv1.harbor.test@HARBOR.TEST
Expiration date: [never]
Last password change: Thu Dec 24 01:06:43 UTC 2026
Password expiration date: [never]
Maximum ticket life: 0 days 10:00:00
Maximum renewable life: 7 days 00:00:00
Last modified: Thu Dec 24 01:06:43 UTC 2026 (alice/admin@HARBOR.TEST)
Last successful authentication: [never]
Last failed authentication: [never]
Failed password attempts: 0
Number of keys: 2
Key: vno 2, aes256-cts-hmac-sha1-96
Key: vno 2, aes128-cts-hmac-sha1-96
MKey: vno 1
Attributes: REQUIRES_PRE_AUTH
Policy: [none]
```

The keytab holds two entries, one key per encryption type, the two that `supported_enctypes` names in
the realm's `kdc.conf`. Both are version 2, and so are the keys in the KDC's database: the two copies
match, which is what lets `srv1` open tickets. The version is 2, not 1, because `ktadd` randomized the
keys again as it wrote them (MIT kadmin docs). `addprinc -randkey` had made a first key; `ktadd` replaced
it with a new one, under the next version number.

That is worth remembering: running `ktadd` again for the same principal makes a new key, and any other
keytab still holding the old one stops working.

`ktadd -norandkey` keeps the keys and their versions, but only an administrator with the extract privilege
`e` may use it, which the `*` in Harbor's `kadm5.acl` doesn't include (MIT kadm5.acl docs).
`krb-tickets-keys` comes back to key versions.

The keytab is `-rw------- root root`: only root reads it. The ticket limits, 10 hours and 7 days, are the
realm's `max_life` and `max_renewable_life` from `krb-tickets-realm`, and `REQUIRES_PRE_AUTH` is its
`default_principal_flags = +preauth`.

```quiz
question: "Why does srv1 need a keytab, when alice needs only her password?"
choices:
  - text: "srv1 has to open tickets on its own, with no person there to type a password"
    correct: true
    why: "A keytab holds the server's long-term keys so it can accept tickets without anyone typing anything (MIT keytab docs)."
  - text: "The keytab holds alice's ticket for srv1"
    why: "Tickets live in the client's credential cache on ws1. The keytab holds srv1's own keys."
  - text: "srv1 sends the keytab to kdc1 each time alice signs in"
    why: "kdc1 isn't asked during the sign-in at all, and a keytab should never leave the host it belongs to."
```

## Part 2 — sshd accepts GSSAPI

### The idea

A key in a keytab does nothing until a service uses it. OpenSSH's `sshd` doesn't accept GSS-API sign-in
unless `GSSAPIAuthentication yes` is set (sshd_config(5)). On Debian, `/etc/ssh/sshd_config` reads every
`*.conf` file in `/etc/ssh/sshd_config.d/` through an `Include` line near its top, so a small file of its
own keeps the change apart from the packaged file. `sshd -T` prints the settings `sshd` actually runs
with, after every file is read (sshd(8)): it is the way to check a change, not reading the files.

```show
title: "sshd -T on srv1, before and after"
text: "Step through the GSSAPI settings sshd runs with, before and after kerberos.conf."
simplifies: "Only the gssapi lines of sshd -T are shown; gssapikexalgorithms is left out."
scene:
  type: table
  from: "krb-tickets-ssh, sshd -T | grep gssapi on srv1"
tables:
  "sshd -T":
    columns: [setting, before, after]
    rows:
      - [gssapiauthentication, "no", "-"]
      - [gssapicleanupcredentials, "yes", "-"]
      - [gssapistrictacceptorcheck, "yes", "-"]
      - [gssapikeyexchange, "no", "-"]
simulate:
  - caption: "Before: sshd runs with the defaults. gssapiauthentication no: srv1 doesn't offer Kerberos sign-in, whatever its keytab holds."
    mark: {"sshd -T": {gssapiauthentication: bad}}
  - caption: "kerberos.conf sets GSSAPIAuthentication yes and GSSAPICleanupCredentials yes, and ssh is restarted."
    tables: {"sshd -T": {set: [[gssapiauthentication, "no", "yes"], [gssapicleanupcredentials, "yes", "yes"]]}}
    mark: {"sshd -T": {gssapiauthentication: ok}}
  - caption: "The strict acceptor check stays yes, its default: alice's ticket must be for host/ and srv1's own host name."
    tables: {"sshd -T": {set: [[gssapistrictacceptorcheck, "yes", "yes"], [gssapikeyexchange, "no", "no"]]}}
  - caption: "Outcome: sshd now offers gssapi-with-mic. GSSAPI key exchange stays off; this lab uses Kerberos only to sign the user in."
```

First, see what `srv1` offers today. On `srv1`:

```bash on:srv1
sshd -T | grep gssapi
```

```text
gssapiauthentication no
gssapicleanupcredentials yes
gssapikeyexchange no
gssapistrictacceptorcheck yes
gssapistorecredentialsonrekey no
gssapikexalgorithms gss-group14-sha256-,gss-group16-sha512-,gss-nistp256-sha256-,gss-curve25519-sha256-,gss-group14-sha1-,gss-gex-sha1-
```

And from `ws1`, as alice, with a fresh TGT, try a ticket sign-in anyway (`-n` stops `ssh` reading the rest of the block):

```bash on:ws1
su - alice
kinit alice
ssh -n -v -o GSSAPIAuthentication=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new srv1.harbor.test id
exit
```

`kinit` asks `Password for alice@HARBOR.TEST:`; type `Alice-2026`. `ssh -v` prints many lines; these
are the ones that matter:

```text
debug1: Authentications that can continue: publickey,password
debug1: Next authentication method: publickey
alice@srv1.harbor.test: Permission denied (publickey,password).
```

`srv1` offers two methods, `publickey` and `password`, and no GSSAPI. alice has a TGT, and her ssh is
willing, but `srv1` doesn't ask for a ticket, so ssh never gets one. alice has no SSH key, `BatchMode`
forbids the password prompt (ssh_config(5)), and she has no password on `srv1` anyway: refused.

**Predict.** After the change, which methods will `srv1` list in `Authentications that can continue`?

**Task 2.** On `srv1`, turn on GSSAPI sign-in in a file of its own, restart the SSH server, and check
what `sshd` runs with:

```bash on:srv1
printf 'GSSAPIAuthentication yes\nGSSAPICleanupCredentials yes\n' > /etc/ssh/sshd_config.d/kerberos.conf
systemctl restart ssh
sshd -T | grep gssapi
```

- `GSSAPICleanupCredentials yes` is already the default; writing it down says on purpose that tickets
  passed to `srv1` are destroyed when the user logs out (sshd_config(5)).
- On Debian the SSH server's unit is `ssh`, not `sshd`.

### What happened

```text
gssapiauthentication yes
gssapicleanupcredentials yes
gssapikeyexchange no
gssapistrictacceptorcheck yes
gssapistorecredentialsonrekey no
gssapikexalgorithms gss-group14-sha256-,gss-group16-sha512-,gss-nistp256-sha256-,gss-curve25519-sha256-,gss-group14-sha1-,gss-gex-sha1-
```

`gssapiauthentication yes`: the file was read, and `sshd` runs with it. `gssapistrictacceptorcheck yes`
is the default: a client must authenticate against the host service on `srv1`'s current host name
(sshd_config(5)), so only a ticket for `host/srv1.harbor.test` will do, not one for any other key that
happens to sit in the keytab. `gssapikeyexchange` belongs to a second use of GSS-API, for the SSH key
exchange itself (RFC 4462 §2); it stays at its default, no (sshd_config(5)).

```quiz
question: "srv1's keytab holds the right key, but sshd -T still says gssapiauthentication no. What happens when alice, with a TGT, runs ssh srv1.harbor.test?"
choices:
  - text: "She signs in with her ticket: the keytab is all srv1 needs"
    why: "The keytab is only the key. sshd doesn't offer gssapi-with-mic while GSSAPIAuthentication is no."
  - text: "srv1 doesn't offer GSSAPI, so ssh never asks kdc1 for a ticket, and moves on to the methods srv1 does offer"
    correct: true
    why: "Before Task 2, srv1 listed only publickey and password, and alice was refused."
  - text: "kdc1 refuses to issue a ticket for host/srv1"
    why: "kdc1 knows nothing about sshd's settings; it was never asked."
```

## Part 3 — alice signs in with a ticket

### The idea

Now both ends are ready. When alice runs `ssh srv1.harbor.test`, her ssh sees `gssapi-with-mic` in
`srv1`'s list. It needs a ticket for `host/srv1.harbor.test`, so it asks `kdc1` in a TGS exchange,
paid for with her TGT. Then it hands `srv1` that ticket, wrapped in a KRB_AP_REQ, inside SSH's GSS-API
messages. `srv1` opens the ticket with its keytab. No password is typed and `kdc1` takes no part in the last
step (RFC 4120 §3.3, RFC 4462 §3).

```show
title: "ssh srv1.harbor.test with a ticket"
text: "Step through the TGS exchange for host/srv1, then the AP-REQ inside SSH's gssapi-with-mic."
simplifies: "The SSH key exchange and the encryption around every SSH message are left out; GSS-API tokens are labeled with the Kerberos message they carry."
scene:
  type: ladder
  from: "krb-tickets-ssh, alice on ws1: ssh srv1.harbor.test id, with GSSAPIAuthentication yes"
  parties: [{ws1: "ssh (ws1, alice)"}, {kdc1: "kdc1 (KDC)"}, {srv1: "sshd (srv1)"}]
simulate:
  - caption: "srv1 lists the methods it allows: publickey, gssapi-keyex, gssapi-with-mic, password. ssh, told GSSAPIAuthentication yes, picks gssapi-with-mic."
    send: [{from: srv1, to: ws1, label: "can continue: ...gssapi-with-mic..."}]
  - caption: "alice's cache holds only her TGT. ssh asks for host@srv1.harbor.test (RFC 4462 §7.1), which Kerberos names host/srv1.harbor.test. The TGS-REQ carries the TGT and an authenticator."
    send: [{from: ws1, to: kdc1, label: "TGS-REQ host/srv1.harbor.test",
            pdu: {proto: KRB_TGS_REQ, ticket: "alice's TGT", sname: "host/srv1.harbor.test", realm: "HARBOR.TEST"}, tag: [sname]}]
  - caption: "kdc1 answers with a ticket sealed with srv1's key, version 2, and a session key for alice and srv1, sealed with the TGT's session key."
    send: [{from: kdc1, to: ws1, label: "TGS-REP",
            pdu: {proto: KRB_TGS_REP, ticket: "sealed: host/srv1 key, kvno 2", enc-part: "session key for alice and srv1"}, tag: [ticket]}]
    mark: {ws1: "ticket cached"}
  - caption: "ssh starts gssapi-with-mic: a USERAUTH_REQUEST for user alice, listing the Kerberos mechanism. sshd answers GSSAPI_RESPONSE: Kerberos it is (RFC 4462 §3.2, §3.3)."
    send: [{from: ws1, to: srv1, label: "USERAUTH_REQUEST gssapi-with-mic"}, {from: srv1, to: ws1, label: "GSSAPI_RESPONSE: Kerberos"}]
  - caption: "The first GSSAPI_TOKEN carries the KRB_AP_REQ: the ticket for host/srv1 and a fresh authenticator (RFC 4462 §3.4, RFC 4121 §4.1)."
    send: [{from: ws1, to: srv1, label: "GSSAPI_TOKEN (KRB_AP_REQ)",
            pdu: {proto: KRB_AP_REQ, ticket: "sealed: host/srv1 key, kvno 2", authenticator: "alice@HARBOR.TEST, time, sealed"}, tag: [ticket]}]
  - caption: "sshd opens the ticket with key version 2 from /etc/krb5.keytab, checks the authenticator, the time and the replay cache. The ticket is for host/srv1.harbor.test, so the strict acceptor check passes."
    mark: {srv1: "alice verified"}
  - caption: "If the client asked for mutual authentication, srv1's answer token carries a KRB_AP_REP, and alice's side knows it reached the real srv1 (RFC 4120 §3.2.4)."
    send: [{from: srv1, to: ws1, label: "GSSAPI_TOKEN (KRB_AP_REP)"}]
  - caption: "ssh sends GSSAPI_MIC: a checksum over this SSH session's identifier, the user name and the method, made with the session key (RFC 4462 §3.5). It binds the sign-in to this one connection."
    send: [{from: ws1, to: srv1, label: "GSSAPI_MIC"}]
  - caption: "sshd checks the MIC and maps alice@HARBOR.TEST to the local account alice. USERAUTH_SUCCESS; id runs as alice. kdc1 was asked once, in the TGS exchange, and not since."
    send: [{from: srv1, to: ws1, label: "USERAUTH_SUCCESS"}]
```

**Predict.** After the login, `klist` lists alice's tickets. How many, and for which principals?

**Task 3.** On `ws1`, become alice, tell her ssh to use GSSAPI for Harbor's machines, get a TGT, and
sign in to `srv1`:

```bash on:ws1
su - alice
mkdir -p ~/.ssh
printf 'Host *.harbor.test\n    GSSAPIAuthentication yes\n' > ~/.ssh/config
chmod 600 ~/.ssh/config
kinit alice
ssh -n -v -o BatchMode=yes -o StrictHostKeyChecking=accept-new srv1.harbor.test id
klist
```

- `su - alice` first: a ticket cache belongs to the user who runs `kinit`, by default
  `FILE:/tmp/krb5cc_<uid>` (MIT defaults page), and `klist` reads the cache of the user who runs it.
- `Host *.harbor.test` limits the setting to Harbor's names (ssh_config(5)); the `GSSAPIAuthentication yes`
  line is the client half of what you did on `srv1` in Task 2.
- `kinit` asks for alice's password, `Alice-2026`. That is the only password of this part.
- `StrictHostKeyChecking=accept-new` trusts `srv1`'s host key the first time, as answering `yes` would.
  `BatchMode=yes` forbids any prompt, so a password prompt can't hide a failed ticket sign-in.

### What happened

`ssh -v`, the lines that matter:

```text
debug1: Authentications that can continue: publickey,gssapi-keyex,gssapi-with-mic,password
debug1: Next authentication method: gssapi-with-mic
Authenticated to srv1.harbor.test ([10.30.0.21]:22) using "gssapi-with-mic".
uid=1000(alice) gid=1000(alice) groups=1000(alice)
```

`srv1` now lists four methods. `gssapi-with-mic` is the one from Task 2; `gssapi-keyex` is RFC 4462's
other user method, which works only after a GSS-API key exchange (§4), and that is off. ssh picked
`gssapi-with-mic`, it worked, and `id` ran on `srv1` as alice, a local account with no password. Her
password went only to `kdc1`, through `kinit`, before the SSH connection was ever opened.

`klist` now lists two tickets: her TGT, `krbtgt/HARBOR.TEST@HARBOR.TEST`, and a new one for
`host/srv1.harbor.test@HARBOR.TEST`, left by the TGS exchange. That second ticket is what the lab's
check looks for. Sign in again while it lasts and ssh uses it from the cache, without asking `kdc1`.

### Without a ticket

What does the same login do when alice has no tickets at all? Try it with an empty cache, so her real
one stays as it is:

```bash on:ws1
KRB5CCNAME=FILE:/tmp/no-tickets ssh -o BatchMode=yes srv1.harbor.test id
exit
```

`KRB5CCNAME` points ssh at a cache that doesn't exist, as if `kdestroy` had just emptied hers. `srv1`
still offers `gssapi-with-mic`, but ssh has no ticket and no TGT to get one with, so GSS-API can't start,
and ssh moves on to the next method. `BatchMode` forbids the password prompt, and ssh ends with
`Permission denied`. Without `BatchMode` it would ask for a password, and on `srv1` alice has none that
works: the ticket is her only way in. The lab's check makes this same attempt.

```quiz
question: "alice signed in to srv1 with her ticket. Then kdc1 goes down. She signs in to srv1 again, ten minutes later. What happens?"
choices:
  - text: "It works: her cache already holds a ticket for host/srv1, and the AP exchange is between ws1 and srv1 only"
    correct: true
    why: "The TGS exchange happened at the first login. While the ticket for host/srv1 lasts, ssh uses it without asking kdc1."
  - text: "It fails: sshd asks kdc1 to check every ticket"
    why: "srv1 checks the ticket itself, with the key in its keytab; that is why it needs one."
  - text: "It asks for her password, and kdc1 checks it"
    why: "No password is involved in gssapi-with-mic, and kdc1 is down anyway."
```

### What srv1's log says

The server keeps its own record: `sshd` logs a line for every successful sign-in, with the method, the
account, the client's address and, for GSSAPI, the principal the ticket named. When a login works or fails in
a way you don't expect, this line on the server, not the client's output, is what tells you how the user got in.

```show
title: "One Accepted line from srv1's journal"
text: "Step through the fields sshd logged for alice's Kerberos sign-in."
simplifies: "The line is split into fields; sshd writes it as one line of text."
scene:
  type: table
  from: "krb-tickets-ssh, journalctl -u ssh on srv1 after Task 3"
tables:
  "Accepted line":
    columns: [field, value, means]
    rows: []
simulate:
  - caption: "The method: how the user proved who they are."
    tables: {"Accepted line": {set: [[method, gssapi-with-mic, "a ticket, in GSS-API"]]}}
    mark: {"Accepted line": {method: ok}}
  - caption: "The local account the session runs as, and where the client connected from: ws1's address and its source port."
    tables: {"Accepted line": {set: [[account, alice, "the local user on srv1"], [from, "10.30.0.31 port 55200", "ws1"]]}}
  - caption: "ssh2, the protocol, then the client principal from the ticket."
    tables: {"Accepted line": {set: [[principal, "alice@HARBOR.TEST", "who the KDC says this is"]]}}
    mark: {"Accepted line": {principal: ok}}
  - caption: "Outcome: account and principal side by side. The account says what alice may do on srv1; the principal says who the realm vouched for."
```

On `srv1`, find the sign-ins in the SSH server's journal. The check for Task 3 reads this line too:

```bash on:srv1
journalctl -u ssh | grep Accepted
```


```text
Dec 24 01:06:44 srv1 sshd-session[441]: Accepted gssapi-with-mic for alice from 10.30.0.31 port 55200 ssh2: alice@HARBOR.TEST
Dec 24 01:06:44 srv1 sshd-session[493]: Accepted gssapi-with-mic for alice from 10.30.0.31 port 55202 ssh2: alice@HARBOR.TEST
```

One line per login, each from its own `sshd-session` process; here alice signed in twice. Both say
`gssapi-with-mic`, and both end with `alice@HARBOR.TEST`, the principal in the ticket. The principal
`alice@HARBOR.TEST` maps to the local name `alice` by Kerberos's `DEFAULT` rule: a one-part principal in
the default realm, `HARBOR.TEST` in `srv1`'s `krb5.conf`, becomes the user of the same name (krb5.conf,
`auth_to_local`). The attempts that failed in Part 2 and in "Without a ticket" leave no
`Accepted` line.

```quiz
question: "Which line of srv1's log shows that alice signed in with a ticket, and not with a password?"
choices:
  - text: "Accepted gssapi-with-mic for alice ... ssh2: alice@HARBOR.TEST"
    correct: true
    why: "The method is gssapi-with-mic, and the line names the Kerberos principal from the ticket."
  - text: "There is no way to tell on the server; only ssh -v on ws1 says it"
    why: "sshd logs the method of every successful sign-in."
  - text: "The line from kdc1's log, since kdc1 checked the ticket"
    why: "kdc1 issued the ticket; srv1 checked it, with its keytab, and srv1 logged the sign-in."
```

## Part 4 — A shared account: .k5login

### The idea

So far each principal signed in to the account of the same name, by the `DEFAULT` rule. Harbor's servers
have a shared account, `ops`, with no password, so nobody has to share a secret. Who may sign in as `ops`?

A file in its home folder says: `.k5login` lists principals, one per line, and each may sign in as the
account that owns the home folder (MIT, .k5login). Once it exists, only those principals may, and it must
belong to the user or root (krb5.conf(5), `k5login_authoritative`, on by default, and `k5login_directory`).

The trade-off is scale: a per-account file is explicit for one shared account, but each account and each
server needs its own file. Harbor's operator is bob.

```show
title: "Who may sign in as ops on srv1"
text: "Step through bob's and alice's ssh ops@srv1.harbor.test, before and after the .k5login."
simplifies: "The TGS and AP exchanges are left out: both have valid tickets for srv1 throughout."
scene:
  type: table
  from: "krb-tickets-ssh, OpenSSH and MIT Kerberos on srv1: ~ops/.k5login"
tables:
  "ssh ops@srv1.harbor.test":
    columns: [principal, no .k5login, ".k5login: bob@HARBOR.TEST"]
    rows:
      - ["bob@HARBOR.TEST", "-", "-"]
      - ["alice@HARBOR.TEST", "-", "-"]
simulate:
  - caption: "No .k5login: the DEFAULT rule maps bob@HARBOR.TEST to bob, not ops, so sshd refuses him as ops. alice the same."
    tables: {"ssh ops@srv1.harbor.test": {set: [["bob@HARBOR.TEST", refused, "-"], ["alice@HARBOR.TEST", refused, "-"]]}}
  - caption: "~ops/.k5login names bob@HARBOR.TEST, owned by ops. bob's ticket now opens the ops account."
    tables: {"ssh ops@srv1.harbor.test": {set: [["bob@HARBOR.TEST", refused, signed in]]}}
    mark: {"ssh ops@srv1.harbor.test": {"bob@HARBOR.TEST": ok}}
  - caption: "alice isn't in the file. Her ticket is just as valid, and she is still refused as ops."
    tables: {"ssh ops@srv1.harbor.test": {set: [["alice@HARBOR.TEST", refused, refused]]}}
    mark: {"ssh ops@srv1.harbor.test": {"alice@HARBOR.TEST": bad}}
  - caption: "Outcome: the ticket says who you are; the server's own file says which account that person may use."
```

**Predict.** Once `~ops/.k5login` lists only bob, can bob still sign in to his own account `bob`?

**Task 4.** First try `ops` as bob, with his ticket. bob's password is `Harbor-Bob-2027` since
`krb-tickets-realm`:

```bash on:ws1
su - bob -c 'kinit bob; ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new ops@srv1.harbor.test id'
```

Then, on `srv1`, let bob in as `ops`:

```bash on:srv1
printf 'bob@HARBOR.TEST\n' > /home/ops/.k5login
chown ops:ops /home/ops/.k5login
chmod 644 /home/ops/.k5login
ls -l /home/ops/.k5login
```

And try again, as bob and as alice:

```bash on:ws1
su - bob -c 'ssh -n -o BatchMode=yes ops@srv1.harbor.test id'
su - alice -c 'ssh -n -o BatchMode=yes ops@srv1.harbor.test id'
```

```bash on:srv1
journalctl -u ssh | grep -E 'ops|Accepted' | tail -6
```

### What happened

bob's first try, before the file:

```text
ops@srv1.harbor.test: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password).
```

After it, bob's and then alice's:

```text
uid=1002(ops) gid=1002(ops) groups=1002(ops)
```

```text
ops@srv1.harbor.test: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password).
```

`srv1`'s journal says who was let in, and by what rule (trimmed to the lines about `ops`):

```text
Dec 25 23:30:59 srv1 sshd-session[625]: Authorized to ops, krb5 principal bob@HARBOR.TEST (krb5_kuserok)
Dec 25 23:30:59 srv1 sshd-session[625]: Accepted gssapi-with-mic for ops from 10.30.0.31 port 56898 ssh2: bob@HARBOR.TEST
Dec 25 23:31:38 srv1 sshd-session[681]: Connection closed by authenticating user ops 10.30.0.31 port 39396 [preauth]
```

`krb5_kuserok`, the library's check that reads `.k5login` (MIT, krb5_kuserok), names the account and the
principal. alice's attempt left only `Connection closed ... [preauth]`. She still signed in as `alice`: the
file changes nothing for other accounts.

```quiz
question: "~ops/.k5login lists bob@HARBOR.TEST. Who may now sign in to srv1 as ops with a ticket?"
choices:
  - text: "Only bob@HARBOR.TEST: the file lists who may use the account, and nobody else is admitted"
    correct: true
    why: "With k5login_authoritative on, its default, a principal must be in the file once it exists (krb5.conf(5))."
  - text: "bob, and anyone else in HARBOR.TEST with a valid ticket"
    why: "A valid ticket proves who you are; the file decides whether that person may be ops."
  - text: "Anyone, because ops has no password"
    why: "No password means no password sign-in. GSSAPI sign-in still asks .k5login, or the auth_to_local rules."
```

## Part 5 — A mapping rule: auth_to_local

### The idea

`.k5login` works one account at a time, which doesn't scale when an organization wants a uniform mapping
across a whole class of principals. A rule in `krb5.conf` solves that centrally: the `auth_to_local` lines
of the realm's block in `[realms]` turn a principal into a local user name, and the `DEFAULT` rule works
only for one-part principals in the default realm ([MIT krb5.conf, auth_to_local](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html)).
The trade-off, in this lab's words rather than MIT's, is precision: the rule is a pattern, so a loose pattern
would match more principals than you meant, and every piece of it matters.

alice has a second principal, `alice/admin`, for administration. Harbor wants her admin ticket to sign her
in to her own account on `srv1` too, so she needn't keep two TGTs. A rule has the form
`RULE:[n:string](regexp)s/pattern/replacement/g` (krb5.conf(5)):

| Part | Here | Does |
|---|---|---|
| `[2:$1;$2@$0]` | two-part principals only | builds the text `alice;admin@HARBOR.TEST` from `alice/admin@HARBOR.TEST` |
| `(^.*;admin@HARBOR\.TEST$)` | a regular expression | the rule applies only if that text matches: `/admin` principals of this realm |
| `s/;admin@HARBOR\.TEST$//` | a substitution | cuts the instance and realm off, leaving `alice` |

The `DEFAULT` line after it keeps one-part principals working; a principal no rule maps gets no account.

```show
title: "alice/admin@HARBOR.TEST through srv1's auth_to_local"
text: "Step through how srv1 turns a principal into a local user name, before and after the rule."
simplifies: "Only the two rules of srv1's HARBOR.TEST block are shown."
scene:
  type: table
  from: "krb-tickets-ssh, MIT Kerberos on srv1: auth_to_local, ssh with an alice/admin ticket"
tables:
  "auth_to_local on srv1":
    columns: [principal, rule, local name, ssh alice@srv1]
    rows: []
simulate:
  - caption: "Before: only DEFAULT. alice@HARBOR.TEST is one part, in the default realm: it maps to alice."
    tables: {"auth_to_local on srv1": {set: [["alice@HARBOR.TEST", DEFAULT, alice, signed in]]}}
  - caption: "alice/admin@HARBOR.TEST has two parts: DEFAULT doesn't apply, no local name, refused."
    tables: {"auth_to_local on srv1": {set: [["alice/admin@HARBOR.TEST", "DEFAULT (does not apply)", "none", refused]]}}
    mark: {"auth_to_local on srv1": {"alice/admin@HARBOR.TEST": bad}}
  - caption: "The RULE line builds alice;admin@HARBOR.TEST, the regexp matches, the substitution leaves alice."
    tables: {"auth_to_local on srv1": {set: [["alice/admin@HARBOR.TEST", "RULE:[2:$1;$2@$0]…", alice, signed in]]}}
    mark: {"auth_to_local on srv1": {"alice/admin@HARBOR.TEST": ok}}
  - caption: "Outcome: one rule maps every /admin principal of HARBOR.TEST to its owner's account, on this server only."
```

**Predict.** After the rule, could `bob/admin@HARBOR.TEST`, if it existed, sign in to `srv1` as `bob`?

**Task 5.** On `ws1`, get a TGT for `alice/admin` into a cache of its own and try alice's account on
`srv1`. Then add the rule to `srv1`'s `krb5.conf`, after `admin_server` in the `HARBOR.TEST` block, and try
again:

```bash on:ws1
su - alice -c 'kinit -c FILE:/tmp/adm alice/admin; KRB5CCNAME=FILE:/tmp/adm ssh -n -o BatchMode=yes alice@srv1.harbor.test id'
```

```bash on:srv1
sed -i 's|^        admin_server = kdc1.harbor.test$|&\n        auth_to_local = RULE:[2:$1;$2@$0](^.*;admin@HARBOR\\.TEST$)s/;admin@HARBOR\\.TEST$//\n        auth_to_local = DEFAULT|' /etc/krb5.conf
grep -n -A6 'HARBOR.TEST = {' /etc/krb5.conf
```

```bash on:ws1
su - alice -c 'KRB5CCNAME=FILE:/tmp/adm ssh -n -o BatchMode=yes alice@srv1.harbor.test id; KRB5CCNAME=FILE:/tmp/adm klist'
```

- `kinit` asks for alice/admin's password, `Admin-2026`. `-c FILE:/tmp/adm` keeps alice's own cache as it is.
- The `sed` adds two lines after `admin_server`; `\\.` writes `\.`, a literal dot. sshd needs no restart.

### What happened

Before the rule:

```text
alice@srv1.harbor.test: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password).
```

The `HARBOR.TEST` block on `srv1` after the `sed`:

```text
7:    HARBOR.TEST = {
8-        kdc = kdc1.harbor.test
9-        admin_server = kdc1.harbor.test
10-        auth_to_local = RULE:[2:$1;$2@$0](^.*;admin@HARBOR\.TEST$)s/;admin@HARBOR\.TEST$//
11-        auth_to_local = DEFAULT
12-    }
```

And the same `ssh`, with the same `alice/admin` ticket:

```text
uid=1000(alice) gid=1000(alice) groups=1000(alice)
Ticket cache: FILE:/tmp/adm
Default principal: alice/admin@HARBOR.TEST

Valid starting     Expires            Service principal
12/25/26 23:35:16  12/26/26 09:35:16  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/26/26 23:35:16
12/25/26 23:35:17  12/26/26 09:35:16  host/srv1.harbor.test@HARBOR.TEST
	renew until 12/26/26 23:35:16
```

`srv1`'s journal names the principal:

```text
Dec 25 23:35:17 srv1 sshd-session[954]: Accepted gssapi-with-mic for alice from 10.30.0.31 port 56402 ssh2: alice/admin@HARBOR.TEST
```

Nothing changed on the KDC: the mapping is `srv1`'s own, and a server without the rule still refuses it.

```quiz
question: "Which of these principals does srv1's RULE line map to the local user bob?"
choices:
  - text: "bob/admin@HARBOR.TEST"
    correct: true
    why: "Two parts, so [2:$1;$2@$0] builds bob;admin@HARBOR.TEST, the regexp matches, and the substitution leaves bob."
  - text: "bob@HARBOR.TEST"
    why: "One part: [2:…] doesn't apply. The DEFAULT line after the rule maps him to bob."
  - text: "bob/admin@PARTNER.TEST"
    why: "The text becomes bob;admin@PARTNER.TEST, which the regexp, anchored on @HARBOR\\.TEST$, doesn't match."
```

## Summary

- A server that accepts tickets needs a principal of its own and a copy of that principal's key in a
  keytab. You made both for srv1 in one kadmin session on srv1, so the key was never copied as a file.
- Writing a key into a keytab with ktadd also makes a new key, which is why srv1's keys are version 2, and
  why any older keytab for the same principal stops working.
- SSH carries Kerberos inside GSS-API. The client's ticket travels in the sign-in messages, and a message
  integrity code ties the sign-in to that one SSH connection.
- GSS-API sign-in is off by default on both sides, so both the SSH server and the client must be told to
  use it.
- alice signed in to srv1 with a ticket: her password went only to kdc1, and srv1 opened the ticket with
  its keytab without asking the KDC.
- The server's log, not the client's output, records how a user got in: the method, the account and the
  principal.
- The ticket proves who someone is, and the server decides which account that may be: the default rule
  maps a principal to the account of the same name, a .k5login file names who may use one account, and a
  mapping rule covers a whole class of principals.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Host principal | the principal for remote login to a server: the service name host, then the server's full DNS name in lower case | A host principal and its keytab |
| Keytab | a file of long-term keys, so a server can open tickets with nobody there to type a password | A host principal and its keytab |
| Key version number (kvno) | the version of a principal's key, written in every ticket so the server knows which key to use | A host principal and its keytab |
| GSS-API | a general security interface, independent of the mechanism underneath, that SSH uses to carry Kerberos | Kerberos inside SSH: gssapi-with-mic |
| Message integrity code (MIC) | a check value over the SSH session identifier, the user name and the method, which ties the sign-in to one connection | Kerberos inside SSH: gssapi-with-mic |
| Strict acceptor check | the server accepts tickets only for the host service on its own current host name | The settings on each side |
| Default mapping rule | maps a one-part principal in the default realm to the local user of the same name | What srv1's log says |
| .k5login | a file in an account's home folder that lists the only principals allowed to sign in as that account | Part 4 — A shared account: .k5login |
| Mapping rule (auth_to_local) | a pattern in the server's Kerberos settings that turns principals into local user names | Part 5 — A mapping rule: auth_to_local |

## Verify

```bash
labctl check krb-tickets-ssh
```

## Security lens

- **The keytab is the server's password.** Keep it root-only (`600 root`), on the host it belongs to, and
  never send it over the network in the clear (MIT application servers docs). Whoever reads it can accept
  tickets as `srv1`.
- **No password reaches the server.** alice's password went only to `kdc1`; `srv1` saw a ticket it could
  check and a MIC bound to the connection. A server that is broken into collects no passwords from
  Kerberos sign-ins.
- **Keep the strict acceptor check.** With `GSSAPIStrictAcceptorCheck yes`, `sshd` accepts tickets only for
  its own host service and host name (sshd_config(5)); turning it off widens what `sshd` will accept to
  every key in the keytab.
- **Authentication is not authorization.** The ticket proves who this is (RFC 4120 §1.4); `.k5login` and
  `auth_to_local` on `srv1` decide which account that may be.

## Further consideration

1. You run `ktadd` for `host/srv1.harbor.test` a second time, on `srv1`. What happens to tickets for
   `srv1` that people already hold, and to a copy of the old keytab elsewhere?
2. alice runs `ssh 10.30.0.21` instead of `ssh srv1.harbor.test`. Which name does ssh ask the KDC for
   then, and does the `Host *.harbor.test` block in her `~/.ssh/config` apply at all?
3. Kerberos sign-in only proves who alice is. What would it take for `srv1` to know her groups from the
   directory, as the System Security Services Daemon (SSSD) gave them in `id-ldap`?

## Reference

- [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120.html): Kerberos V5. Authorization (§1.4), password guessing (§1.6), the AP exchange
  and mutual authentication (§3.2, §3.2.4), the TGS exchange (§3.3), the key version number in a ticket
  (§5.3), service principal names (§6.2.1)
- [RFC 4462](https://www.rfc-editor.org/rfc/rfc4462.html): GSS-API authentication for SSH, dated May 2006 (Introduction). GSS-API key exchange
  (§2), the `gssapi-with-mic` messages and the MIC (§3.2–§3.5), `gssapi-keyex` (§4), the `host@` name (§7.1)
- [RFC 2743](https://www.rfc-editor.org/rfc/rfc2743.html): GSS-API version 2, the mechanism-independent
  interface that SSH and Kerberos meet through
- [RFC 4121](https://www.rfc-editor.org/rfc/rfc4121.html): the Kerberos mechanism of GSS-API; the initial context
  token carries KRB_AP_REQ (§4.1)
- [kadmin and kadmin.local (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html):
  kadmin through kadmind, `addprinc -randkey`, `ktadd` randomizing keys, `-norandkey`, `getprinc`
- [kadm5.acl (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kadm5_acl.html):
  the extract privilege `e`, not included in `*`
- [Application servers (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/appl_servers.html):
  keytabs "analogous to a user's password", readable only by root, made on the host they belong to
- [krb5.conf (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `auth_to_local` and its `DEFAULT` rule
- [keytab (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/basic/keytab_def.html): what a keytab
  holds, `klist -k`
- [klist (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html):
  `-k`, `-t`, `-e`
- [MIT Kerberos defaults](https://web.mit.edu/kerberos/krb5-latest/doc/mitK5defaults.html): keytab
  `/etc/krb5.keytab`, credential cache `FILE:/tmp/krb5cc_%{uid}`
- [Principal names and DNS (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/princ_dns.html):
  `host/hostname` service principals
- [sshd_config(5)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html):
  `GSSAPIAuthentication`, `GSSAPICleanupCredentials`, `GSSAPIStrictAcceptorCheck`, `GSSAPIKeyExchange`,
  `Include`, first value wins
- [sshd(8)](https://manpages.debian.org/trixie/openssh-server/sshd.8.en.html): `sshd -T`
- [ssh_config(5)](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html):
  `GSSAPIAuthentication`, `BatchMode`, `Host`, the order settings are read in
