# Keeping the keys healthy

## Introduction

**What this lab is about.** `krb-primer` tells Kerberos's story, and `krb-reading-trust` explains the keys
behind every ticket and why a service keeps its old key for a while after a change. Every long-term key
has a key version number (kvno), and the Key Distribution Center (KDC) writes it into every ticket so the
server knows which of its keys opens it (Request for Comments (RFC) 4120 §5.2.9). That number is what lets
a key change without breaking sign-ins, and this lab does such a change by hand.

**Where AES-only comes from.** Older Kerberos encryption types have aged badly. In October 2018, RFC 8429
began the deprecation of triple DES (3DES) and of the `rc4-hmac` encryption type in Kerberos; `krb-reading-trust` Part 2 tells the
longer story, back to the Data Encryption Standard (DES) of the first Kerberos. Part 6 of this lab moves
every host to the Advanced Encryption Standard (AES) only.

**Where this lab fits.** This is the fifth of the seven `krb-tickets` labs in the Kerberos module,
`id-kerberos`, after `krb-tickets-time-dns`. Next, `krb-tickets-replica` gives the realm a second KDC.

## Before you start

- `krb-tickets-time-dns`: `ws1` takes its time from `ns1`, `files.harbor.test` is an alias for `srv1`,
  `srv1`'s keytab also holds a key for `host/files.harbor.test`, and `ws1` no longer canonicalizes host
  names. This lab starts with all of that in place, and with everything from the labs before it: the realm
  on `kdc1`, `srv1`'s host key, and alice's Secure Shell (SSH) sign-in with a ticket.
- `krb-reading-trust`, "Encryption types" and "Rotating a key without breaking logins": why a principal
  holds one key per encryption type, and why a service keeps its old key for a while after a change. Today
  you do that change on `srv1`, by hand.

## Scenario

Harbor's policy says keys change now and then, and always when someone who had root on a server leaves.
Today you give `srv1` a new host key, check that new tickets use it, and remove the old one, with a spare
ticket from before the change to show what that does. Then every host goes Advanced Encryption Standard
(AES) only, and the realm's own `krbtgt` key, the one that locks every ticket-granting ticket (TGT), changes.

| Node | Role today |
|---|---|
| `kdc1` | the Key Distribution Center (KDC) for `HARBOR.TEST`, and `kadmind`, which makes the new key |
| `srv1` | the server whose host key you change; its keytab is `/etc/krb5.keytab` |
| `ws1` | alice's workstation, where her tickets live |
| `ns1` | the office's Domain Name System (DNS) and time server |
| `kdc2` | a second KDC, idle until `krb-tickets-replica` |
| `kdc3` | the partner company's machine, idle until `krb-tickets-crossrealm` |

**Lab credentials** (lab-local test values): alice `Alice-2026`, bob `Harbor-Bob-2027` (since
`krb-tickets-realm` Part 5), the administrator principal `alice/admin` `Admin-2026`.

> **What's real here.** Kerberos 1.21.3 from the Massachusetts Institute of Technology (MIT), in Debian 13's
> own packages, and OpenSSH, configured as on any Debian server. Only the network is small: one switch, and
> one DNS server for the office's names.

## Concepts for this lab

### Key versions

Every long-term key in the realm has a key version number (kvno). Each time a principal's key changes,
the kvno goes up by one. The KDC writes the kvno into the encrypted part of every ticket, so the server knows
which of its keys opens it: it is "the version number of the key under which data is encrypted" (Request for
Comments (RFC) 4120 §5.2.9).

A **keytab** is the file where a server keeps its long-term keys. It can hold several versions of the same
principal's key side by side, one line per kvno and encryption type (enctype) (MIT kadmin docs, `ktadd`; MIT
klist docs, `-k`).

Four tools let you inspect both sides of a key rotation:

| Tool | Shows |
|---|---|
| `kadmin.local -q "getprinc <principal>"` on `kdc1` | the keys the KDC holds for a principal: `Key: vno N, <enctype>` per key |
| `klist -k -t -e <keytab>` | a keytab's entries: kvno, when each was written (`-t`), and the enctype (`-e`) (MIT klist docs) |
| `kvno <service>` | gets a service ticket and prints its key version number (MIT kvno docs) |
| `klist -e` | each ticket in a cache, with `Etype (skey, tkt)`: the session key's enctype and the ticket's (MIT klist docs) |

### Rotating a key with kadmin

A service key changes in two steps, and the wait between them is a deliberate trade-off. Keeping the old key
in the keytab after adding the new one lets tickets issued under it keep working, but it also means a stolen
old keytab remains usable until the old entries are deleted (MIT k5srvutil docs). Wait out the realm's
maximum ticket lifetime, then remove the old version:

| Step | Command (in `kadmin`, as `alice/admin`) | What it does (MIT kadmin docs) |
|---|---|---|
| 1. new key | `ktadd -k /etc/krb5.keytab host/srv1.harbor.test` | randomizes the principal's key on the KDC and adds the new version to the keytab; older entries stay |
| wait | | until every ticket issued with the old key has expired |
| 2. drop the old key | `ktremove -k /etc/krb5.keytab host/srv1.harbor.test old` | removes all entries for that principal except those with the highest kvno |

`k5srvutil change` and `k5srvutil delold` wrap the same two steps (MIT k5srvutil docs).

### Encryption types

A principal has one key per enctype. `kdc1`'s `kdc.conf` says
`supported_enctypes = aes256-cts-hmac-sha1-96:normal aes128-cts-hmac-sha1-96:normal`, so every key in this
realm is made in the AES types only, AES-256 and AES-128, which is also MIT's default (MIT kdc.conf docs).

Clients still offer older types by default; since release 1.21 an MIT KDC won't issue `des3` or
`arcfour-hmac` session keys unless `allow_des3` or `allow_rc4` turns that back on (MIT encryption types
docs). RFC 8429 deprecated both (§5.2, §6.2):

- Triple-DES, a form of the Data Encryption Standard (DES), inherits single-DES's 64-bit block size, so enough
  ciphertext under one key risks block collisions.
- Rivest Cipher 4 (RC4), which MIT calls arcfour, derives its key from a single unsalted Message Digest 4
  (MD4) hash of the password.

The permitted enctypes setting lists the types a host accepts. `krb-reading-trust` covers the details.

## Part 1 — What keys the realm holds

### The idea

A key lives in two places: the KDC's database on `kdc1` and the keytab on `srv1`. The KDC locks new tickets
with its newest kvno, and `srv1` must hold that version. alice also keeps a ticket from now in a spare
cache, to try after the old key is gone.

```show
title: "srv1's host key before the change"
text: "Step through where srv1's host key lives, and the ticket alice gets for it."
simplifies: "Each row stands for two keys, aes256 and aes128, with the same kvno. host/files.harbor.test, also in srv1's keytab, is left out."
scene:
  type: table
  from: "krb-tickets-keys, MIT Kerberos 1.21.3: getprinc on kdc1, kvno and klist -e on ws1"
tables:
  "kdc1 database":
    columns: [principal, keys, attributes]
    rows: []
  "alice's tickets on ws1":
    columns: [cache, service, kvno, "Etype (skey, tkt)"]
    rows: []
simulate:
  - caption: "getprinc host/srv1.harbor.test: two keys, both vno 2, one per AES enctype. vno 1 was made by addprinc -randkey in krb-tickets-ssh; ktadd made vno 2."
    tables: {"kdc1 database": {set: [["host/srv1.harbor.test", "vno 2: aes256, aes128", REQUIRES_PRE_AUTH]]}}
  - caption: "bob's keys are made from his password: vno 1 at addprinc, vno 2 after his kpasswd in krb-tickets-realm."
    tables: {"kdc1 database": {set: [["bob", "vno 2: aes256, aes128", REQUIRES_PRE_AUTH]]}}
  - caption: "kvno host/srv1.harbor.test as alice: the KDC issues a ticket locked with srv1's newest key, kvno 2."
    tables: {"alice's tickets on ws1": {set: [["her own", "host/srv1.harbor.test", "2", ""]]}}
  - caption: "The same, into a spare cache, /tmp/old-cc: a ticket-granting ticket (TGT) and a host/srv1 ticket, both aes256 for the session key and for the ticket. This one waits for Part 5."
    tables: {"alice's tickets on ws1": {set: [["/tmp/old-cc", "host/srv1.harbor.test", "2", "aes256, aes256"]]}}
    mark: {"alice's tickets on ws1": {"/tmp/old-cc": warn}}
  - caption: "Outcome: kvno 2 on the KDC, kvno 2 in every ticket alice holds for srv1."
```

**Predict.** srv1's key was made at random and randomized once more; bob changed his password once. Which
kvno will each have?

First read the keys on `kdc1`:

```bash on:kdc1
kadmin.local -q "getprinc host/srv1.harbor.test"
kadmin.local -q "getprinc bob"
```

```text
Authenticating as principal root/admin@HARBOR.TEST with password.
Principal: host/srv1.harbor.test@HARBOR.TEST
Expiration date: [never]
Last password change: Thu Dec 24 01:14:37 UTC 2026
Password expiration date: [never]
Maximum ticket life: 0 days 10:00:00
Maximum renewable life: 7 days 00:00:00
Last modified: Thu Dec 24 01:14:37 UTC 2026 (alice/admin@HARBOR.TEST)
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

…and bob's, trimmed (from a test run of the series):

```text
Failed password attempts: 0
Key: vno 2, aes256-cts-hmac-sha1-96
Key: vno 2, aes128-cts-hmac-sha1-96
MKey: vno 1
Policy: people
```

`host/srv1` is at vno 2: `addprinc -randkey` made version 1 and `ktadd` in `krb-tickets-ssh` randomized
it again (MIT kadmin docs, `ktadd`). bob's are at vno 2 too, for another reason: one `kpasswd`. Both have
exactly the two AES types from `supported_enctypes`. `Last modified` names `alice/admin`, who made srv1's key
over `kadmind`.

**Task 1.** On `ws1`, as alice, get a ticket for `srv1`'s host service and read its key version:

```bash on:ws1
su - alice
kinit alice
kvno host/srv1.harbor.test
exit
```

- `kinit` asks `Password for alice@HARBOR.TEST:`; type `Alice-2026`.
- Note the number `kvno` prints; it was 2 in our run.

Then keep a spare ticket from before the change. As root on `ws1`, get one for alice into a cache of its
own, `/tmp/old-cc`, and leave it there:

```bash on:ws1
KRB5CCNAME=FILE:/tmp/old-cc kinit alice
KRB5CCNAME=FILE:/tmp/old-cc kvno host/srv1.harbor.test
KRB5CCNAME=FILE:/tmp/old-cc klist -e
```

- `KRB5CCNAME` points each command at that cache instead of root's own (MIT kinit docs).
- Type `Alice-2026` again at the prompt.

### What happened

```text
host/srv1.harbor.test@HARBOR.TEST: kvno = 2
Ticket cache: FILE:/tmp/old-cc
Default principal: alice@HARBOR.TEST

Valid starting     Expires            Service principal
12/24/26 01:15:31  12/24/26 11:15:31  krbtgt/HARBOR.TEST@HARBOR.TEST
	renew until 12/25/26 01:15:31, Etype (skey, tkt): aes256-cts-hmac-sha1-96, aes256-cts-hmac-sha1-96 
12/24/26 01:15:31  12/24/26 11:15:31  host/srv1.harbor.test@HARBOR.TEST
	renew until 12/25/26 01:15:31, Etype (skey, tkt): aes256-cts-hmac-sha1-96, aes256-cts-hmac-sha1-96 
```

The ticket says kvno 2, the same as the KDC's database. `klist -e` adds `Etype (skey, tkt)` to each
ticket: the first is the session key's enctype, the second the enctype of the key that locked the ticket,
srv1's own (MIT klist docs). Both are AES-256: the KDC locks a ticket with the first key of the
service's newest kvno, and picks the session key from the types the client asked for, the KDC permits
and the service has (MIT encryption types docs). Look at the times: the
ticket is valid from 01:15:31 to 11:15:31, ten hours, the realm's `max_life`. Remember that end time.

```quiz
question: "kvno printed 2 for host/srv1.harbor.test. Where does that number come from?"
choices:
  - text: "From the ticket: the KDC wrote the version of srv1's key that locked it"
    correct: true
    why: "kvno gets a ticket and prints the key version written in it (MIT kvno docs; RFC 4120 §5.2.9)."
  - text: "From srv1's keytab, which kvno reads over the network"
    why: "kvno never talks to srv1. It asks the KDC for a ticket and reads the number from it."
  - text: "From alice's password, which is version 2"
    why: "alice's own keys are a different principal with their own kvno; this is srv1's key."
```

## Part 2 — A new key for srv1

### The idea

`ktadd` in `kadmin` does two things at once: `kadmind` on `kdc1` gives `host/srv1.harbor.test` a new
random key, version 3, and `kadmin` writes it into `srv1`'s keytab next to version 2 (MIT kadmin docs,
`ktadd`). From that moment the KDC locks every new ticket for `srv1` with kvno 3. Tickets already out,
like the one in `/tmp/old-cc`, still say kvno 2, and `srv1` can still open them, because version 2 is
still in its keytab. That is why the old key stays for now.

```show
title: "ktadd host/srv1.harbor.test"
text: "Step through the key change on kdc1 and in srv1's keytab."
simplifies: "Each row stands for two keys, aes256 and aes128, with the same kvno. host/files.harbor.test is left out of the keytab."
scene:
  type: table
  from: "krb-tickets-keys, MIT Kerberos 1.21.3: kadmin -p alice/admin ktadd on srv1"
tables:
  "kdc1 database":
    columns: [principal, kvno, used for new tickets]
    rows:
      - ["host/srv1.harbor.test", "2", "yes"]
  "srv1 /etc/krb5.keytab":
    columns: [principal, kvno, opens tickets with]
    rows:
      - ["host/srv1.harbor.test (v2)", "2", "kvno 2"]
simulate:
  - caption: "Before: kvno 2 on both sides."
  - caption: "ktadd: kadmind randomizes srv1's key on kdc1. The new version is 3, and the KDC uses it for every new ticket from now on."
    tables: {"kdc1 database": {set: [["host/srv1.harbor.test", "3", "yes"]]}}
  - caption: "kadmin adds kvno 3 to srv1's keytab. The kvno 2 entries stay where they were."
    tables: {"srv1 /etc/krb5.keytab": {set: [["host/srv1.harbor.test (v3)", "3", "kvno 3"]]}}
    mark: {"srv1 /etc/krb5.keytab": {"host/srv1.harbor.test (v2)": warn, "host/srv1.harbor.test (v3)": ok}}
  - caption: "Outcome: srv1 can open tickets of either version. alice's spare ticket, kvno 2, still has a key to match."
```

**Predict.** After `ktadd`, how many lines for `host/srv1.harbor.test` will `klist -k` show on `srv1`?

**Task 2.** On `srv1`, as the administrator `alice/admin`, give srv1's host principal a new key and add it
to the host keytab. Then list the keytab:

```bash on:srv1
kadmin -p alice/admin -q "ktadd -k /etc/krb5.keytab host/srv1.harbor.test"
klist -k -t -e /etc/krb5.keytab
```

- `kadmin` asks `Password for alice/admin@HARBOR.TEST:`; type `Admin-2026`. The lab's own solution script
  passes it with `-w`, because nobody is there to type it; MIT warns that `-w` can show the password to
  other users in the process list (MIT kadmin docs). At a keyboard, let `kadmin` prompt.
- `ktadd` writes the new key in the realm's default enctypes; `-e` would choose others (MIT kadmin docs).

### What happened

The listing from a test run. That run had set up the earlier steps more than once, so `srv1`'s keytab
already held kvno 2, 3 and 4 before this Task; in yours, the old version is 2 and the new one 3:

```text
Keytab name: FILE:/etc/krb5.keytab
KVNO Timestamp         Principal
---- ----------------- --------------------------------------------------------
   2 12/25/26 23:24:30 host/srv1.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   2 12/25/26 23:24:30 host/srv1.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
   3 12/25/26 23:34:18 host/srv1.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   3 12/25/26 23:34:18 host/srv1.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
   4 12/25/26 23:36:13 host/srv1.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   4 12/25/26 23:36:13 host/srv1.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
   2 12/25/26 23:53:39 host/files.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   2 12/25/26 23:53:39 host/files.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
   5 12/25/26 23:59:01 host/srv1.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   5 12/25/26 23:59:01 host/srv1.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
```

`ktadd` appended the new version, in both enctypes, and left every older line alone, the
`host/files.harbor.test` keys from `krb-tickets-time-dns` included. On `kdc1`, `getprinc
host/srv1.harbor.test` shows only the new version, `Key: vno 5` there: the database keeps one, the keytab
keeps them all until you remove them. The KDC uses the newest kvno for every new ticket (MIT encryption
types docs).

Between this step and Task 4, alice's spare ticket keeps working. Per MIT, the old keys stay in the
keytab after a change precisely "so that existing tickets will continue to work" until they expire
(MIT k5srvutil docs, `change`). Part 5 shows what happens to it once they are gone.

```quiz
question: "Right after ktadd, which key does the KDC lock a new ticket for srv1 with?"
choices:
  - text: "kvno 3, the new one"
    correct: true
    why: "ktadd changed the key in the KDC's database; new tickets use it."
  - text: "kvno 2, until ktremove runs"
    why: "ktremove only edits srv1's keytab; the KDC has used the new key since ktadd."
  - text: "Either, chosen by the client"
    why: "The client asks for a service, not a key version. The KDC uses the key it has."
```

## Part 3 — New tickets, new key version

### The idea

alice's own cache still holds the ticket from Task 1, kvno 2, and ssh would reuse it. To see the new key in
use, she throws her tickets away and starts again: a new TGT, then a new ticket for `srv1`, which the KDC
can only lock with kvno 3. `klist -e` then shows which enctype the KDC picked. The KDC picks from what the
client offers, what the KDC permits, and what keys the service has (MIT encryption types docs); with
AES-only keys on `srv1`, the answer can only be AES.

```show
title: "alice's new ticket for srv1"
text: "Step through kdestroy, kinit and kvno on ws1 after the key change."
simplifies: "The AS and TGS exchanges are drawn as one request and one reply each; pre-authentication is left out."
scene:
  type: ladder
  from: "krb-tickets-keys, MIT Kerberos 1.21.3 on ws1; kdc1's journal from a test run of the same image"
  parties: [{ws1: "ws1 (alice)"}, {kdc: "kdc1 (krb5kdc)"}, {srv1: "srv1 (sshd)"}]
simulate:
  - caption: "kdestroy empties alice's cache, and kinit gets a new TGT."
    send: [{from: ws1, to: kdc, label: "AS-REQ alice"}, {from: kdc, to: ws1, label: "AS-REP: TGT"}]
  - caption: "kvno asks for host/srv1.harbor.test. The client offers 8 enctypes, MIT's default list, des3 and arcfour among them."
    send: [{from: ws1, to: kdc, label: "TGS-REQ host/srv1 (8 etypes)",
            pdu: {proto: TGS-REQ, sname: "host/srv1.harbor.test", etype: "18, 17, 20, 19, 16, 23, 25, 26"}, tag: [etype]}]
  - caption: "srv1's keys are aes256 and aes128 only. The KDC locks the ticket with srv1's newest key, kvno 3, aes256, and picks aes256 for the session key too."
    send: [{from: kdc, to: ws1, label: "TGS-REP: ticket kvno 3",
            pdu: {proto: TGS-REP, ticket: "host/srv1, kvno 3", tkt: "aes256-cts-hmac-sha1-96 (18)", ses: "aes256-cts-hmac-sha1-96 (18)"}, tag: [ticket]}]
    mark: {ws1: "kvno = 3"}
  - caption: "ssh shows the new ticket to srv1; the keytab has kvno 3, so it opens. alice is in."
    send: [{from: ws1, to: srv1, label: "AP-REQ (kvno 3)"}, {from: srv1, to: ws1, label: "signed in"}]
    mark: {srv1: "kvno 3 ok"}
```

**Predict.** The client offers eight enctypes, des3 and arcfour among them. Could the KDC have chosen one
of those for the ticket itself?

**Task 3.** On `ws1`, as alice, throw away her tickets, get new ones, read the new ticket's key version
and enctypes, and sign in to `srv1` (`-n` stops `ssh` reading the rest of the block):

```bash on:ws1
su - alice
kdestroy
kinit alice
kvno host/srv1.harbor.test
klist -e
ssh -n srv1.harbor.test id
exit
```

- `kinit` asks for `Alice-2026`. `ssh` uses her ticket: alice's `~/.ssh/config` from `krb-tickets-ssh`
  turns on the Generic Security Service Application Program Interface (GSSAPI) for Harbor's names.
- After `Etype (skey, tkt):` come the session key's enctype, then the ticket key's.

To see the KDC's side, read its journal on `kdc1`. Each line names the enctypes the client offered and
the ones the KDC chose:

```bash on:kdc1
journalctl -u krb5-kdc --since '-5 min' | grep 'host/srv1'
```

### What happened

```text
2
3
aes256-cts-hmac-sha1-96
```

The new ticket has kvno 3, one more than before, and its session key is AES-256. On `kdc1`, a ticket for
`srv1` looks like this in the journal (from a test run of the same image):

```text
Dec 24 01:16:22 kdc1 krb5kdc[431]: TGS_REQ (8 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19), DEPRECATED:des3-cbc-sha1(16), DEPRECATED:arcfour-hmac(23), camellia128-cts-cmac(25), camellia256-cts-cmac(26)}) 10.30.0.31: ISSUE: authtime 1798074982, etypes {rep=aes256-cts-hmac-sha1-96(18), tkt=aes256-cts-hmac-sha1-96(18), ses=aes256-cts-hmac-sha1-96(18)}, alice@HARBOR.TEST for host/srv1.harbor.test@HARBOR.TEST
```

The client offered eight types, with their numbers; the KDC itself marks two `DEPRECATED`. It answered
with type 18, AES-256, for all three: `rep` locks the reply, `tkt` the ticket, `ses` is the session key.
The ticket is locked with the first key of srv1's newest kvno, and srv1's keys are AES only; for the session
key, an MIT 1.21 KDC won't use des3 or arcfour while `allow_des3` and `allow_rc4` are off (MIT encryption
types docs).

```quiz
question: "Why can no ticket for srv1 in this realm be locked with arcfour-hmac, even though ws1 offers it?"
choices:
  - text: "srv1 has no arcfour-hmac key: supported_enctypes made AES keys only"
    correct: true
    why: "A ticket is locked with one of the service's own long-term keys, and srv1 has aes256 and aes128."
  - text: "ws1 lists it last"
    why: "ws1 lists it sixth, and the order doesn't matter here: srv1 simply has no key of that type."
  - text: "arcfour-hmac was removed from MIT Kerberos"
    why: "MIT marks it deprecated and still knows it; the KDC's own log names it as DEPRECATED:arcfour-hmac(23)."
```

## Part 4 — Removing the old key

### The idea

The old key on disk is now only a risk: anyone who copied `srv1`'s keytab before the change could still
open kvno 2 tickets with it, and the reason to change keys is to end that. `ktremove ... old` removes every
entry of the principal except the highest kvno (MIT kadmin docs, `ktremove`). It only edits the keytab;
the KDC stopped using kvno 2 back in Part 2. In a real rotation, you wait first until no kvno 2 ticket can
still be valid. Here you remove it now, while alice's spare ticket is still valid, to see why.

```show
title: "ktremove host/srv1.harbor.test old"
text: "Step through srv1's keytab as ktremove keeps only the newest host key."
simplifies: "Each row stands for two entries, aes256 and aes128, with the same kvno."
scene:
  type: table
  from: "krb-tickets-keys, MIT Kerberos 1.21.3: kadmin ktremove and klist -k -t -e on srv1"
tables:
  "srv1 /etc/krb5.keytab":
    columns: [principal, kvno, written]
    rows:
      - ["host/files.harbor.test (v2)", "2", "01:15:16"]
      - ["host/files.harbor.test (v3)", "3", "01:15:31"]
      - ["host/srv1.harbor.test (v2)", "2", "Task 1 and earlier"]
      - ["host/srv1.harbor.test (v3)", "3", "01:15:35"]
simulate:
  - caption: "Before: two versions of srv1's host key, and two of the alias key from krb-tickets-time-dns."
  - caption: "ktremove ... host/srv1.harbor.test old: every host/srv1 entry below the highest kvno goes."
    tables: {"srv1 /etc/krb5.keytab": {del: ["host/srv1.harbor.test (v2)"]}}
    mark: {"srv1 /etc/krb5.keytab": {"host/srv1.harbor.test (v3)": ok}}
  - caption: "Outcome: srv1 can open kvno 3 tickets for host/srv1, and no others. ktremove named one principal, so host/files kept both versions."
```

**Predict.** `ktremove` names `host/srv1.harbor.test`. Will the `host/files.harbor.test` entries change?

**Task 4.** On `srv1`, as `alice/admin`, remove every version of srv1's host key but the newest from the
keytab, and list it again:

```bash on:srv1
kadmin -p alice/admin -q "ktremove -k /etc/krb5.keytab host/srv1.harbor.test old"
klist -k -t -e /etc/krb5.keytab
```

- Type `Admin-2026` at the prompt; the solution script uses `-w` again.
- `ktremove` also takes a kvno, to remove that version only, or `all` (MIT kadmin docs).

### What happened

```text
Keytab name: FILE:/etc/krb5.keytab
KVNO Timestamp         Principal
---- ----------------- --------------------------------------------------------
   2 12/24/26 01:15:16 host/files.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   2 12/24/26 01:15:16 host/files.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
   3 12/24/26 01:15:31 host/files.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   3 12/24/26 01:15:31 host/files.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
   3 12/24/26 01:15:35 host/srv1.harbor.test@HARBOR.TEST (aes256-cts-hmac-sha1-96) 
   3 12/24/26 01:15:35 host/srv1.harbor.test@HARBOR.TEST (aes128-cts-hmac-sha1-96) 
```

`host/srv1` is down to kvno 3, the key written by Task 2 at 01:15:35, in both AES types. The
`host/files.harbor.test` lines are the alias key from `krb-tickets-time-dns`. In our run its `ktadd` had
run twice by the time this lab started, so it holds kvno 2 and 3; yours may hold one version. Each
`ktadd` makes a new version, and only the newest matches the KDC. `ktremove` named `host/srv1` alone, so
these are untouched; the same `ktremove ... old` would tidy them too.

```quiz
question: "You run ktremove ... old right after ktadd. What changes on kdc1?"
choices:
  - text: "Nothing: ktremove edits only the keytab file on srv1"
    correct: true
    why: "The KDC has used the new key since ktadd. ktremove takes entries out of a keytab (MIT kadmin docs)."
  - text: "kdc1 deletes kvno 2 from its database"
    why: "kdc1 dropped kvno 2 for new tickets at ktadd; ktremove doesn't talk about the database at all."
  - text: "kdc1 re-locks old tickets with kvno 3"
    why: "The KDC never touches a ticket after issuing it; the client holds it."
```

## Part 5 — The ticket that came too early

### The idea

alice's spare ticket in `/tmp/old-cc` was issued at 01:15:31, locked with kvno 2, and is valid until
11:15:31. Nothing about it changed: it is still in the cache, still within its lifetime. But `srv1` no
longer has kvno 2, so it has no key to open it. A ticket can live as long as the realm's `max_life`,
ten hours in Harbor's `kdc.conf`, so after a key change, any ticket issued up to ten hours before it may
still be in use. That is how long to wait before `ktremove ... old` (MIT k5srvutil docs, `delold`).

```show
title: "alice's kvno 2 ticket after ktremove"
text: "Step through ssh with the spare ticket from before the key change."
simplifies: "The GSSAPI exchange inside SSH is drawn as one message each way."
scene:
  type: ladder
  from: "krb-tickets-keys, MIT Kerberos 1.21.3 and OpenSSH: ssh with KRB5CCNAME=FILE:/tmp/old-cc on ws1"
  parties: [{ws1: "ws1 (/tmp/old-cc)"}, {srv1: "srv1 (sshd)"}]
simulate:
  - caption: "ssh finds a valid ticket for host/srv1 in /tmp/old-cc, issued at 01:15:31, valid until 11:15:31. It needs no KDC: it shows the ticket to srv1."
    send: [{from: ws1, to: srv1, label: "AP-REQ: ticket kvno 2",
            pdu: {proto: AP-REQ, ticket: "host/srv1.harbor.test", kvno: "2", enctype: "aes256-cts-hmac-sha1-96"}, tag: [kvno]}]
  - caption: "sshd looks in /etc/krb5.keytab for host/srv1, kvno 2. There is only kvno 3: it can't open the ticket."
    mark: {srv1: "no kvno 2 key"}
  - caption: "GSSAPI fails, BatchMode forbids a password, and ssh gives up."
    send: [{from: srv1, to: ws1, label: "Permission denied"}]
    mark: {ws1: "refused"}
  - caption: "Outcome: a valid ticket, refused. Removing a key early breaks every ticket still locked with it; waiting out max_life (10 h here) means no such ticket is left."
```

**Predict.** Could alice fix this herself, without anyone touching `srv1`?

As root on `ws1`, try the spare ticket, then look at it:

```bash on:ws1
KRB5CCNAME=FILE:/tmp/old-cc ssh -o BatchMode=yes -o GSSAPIAuthentication=yes -o StrictHostKeyChecking=accept-new alice@srv1.harbor.test id
KRB5CCNAME=FILE:/tmp/old-cc klist | tail -3
```

- root's own ssh settings don't turn on GSSAPI, so `-o GSSAPIAuthentication=yes` does it for this one
  command. `BatchMode=yes` stops ssh from asking for a password.
- ssh may first say it added `srv1` to root's known hosts.

### What happened

```text
alice@srv1.harbor.test: Permission denied (publickey,gssapi-keyex,gssapi-with-mic,password).
```

```text
	renew until 12/25/26 01:15:31
12/24/26 01:15:31  12/24/26 11:15:31  host/srv1.harbor.test@HARBOR.TEST
	renew until 12/25/26 01:15:31
```

The ticket is still there and still valid until 11:15:31, and `srv1` refused it anyway. The client side
saw nothing wrong: from `ws1` this is a plain `Permission denied`, with no word about keys. Task 3 showed
that a fresh ticket, kvno 3, works. So alice can fix it herself, with `kdestroy` and `kinit`, as long as
she knows to. Most people won't: they see a server that let them in this morning and refuses them now.
That is why an administrator waits out the longest ticket lifetime before removing old keys.

```quiz
question: "Harbor's max_life is 10 hours. You ran ktadd for srv1 at 09:00. When can ktremove ... old run without breaking anyone's ticket?"
choices:
  - text: "At 19:00 or later: a ticket issued just before 09:00 with kvno 2 lives at most until then"
    correct: true
    why: "No ticket can outlive max_life, so after 10 hours no kvno 2 ticket for srv1 is still valid."
  - text: "Right away, because the KDC has issued kvno 3 since 09:00"
    why: "Tickets issued before 09:00 still say kvno 2, and srv1 needs that key to open them."
  - text: "Never: old keys must stay in the keytab"
    why: "Keeping them forever leaves an old key on disk to be stolen (MIT k5srvutil docs, delold)."
```

## Part 6 — AES only

### The idea

Every request so far offered eight enctypes, two marked `DEPRECATED`: `des3-cbc-sha1`, triple DES, and
`arcfour-hmac`, RC4. The keys are AES only already. What is left is every host: `permitted_enctypes` lists
the types "servers will permit for session keys and for ticket and authenticator encryption", and since 1.18
also what a client asks for (krb5.conf(5)).

```show
title: "permitted_enctypes = the four AES types"
text: "Step through what ws1 offers and gets, before and after the line, and the RC4 request that fails."
simplifies: "Only the enctype lists are shown; the rest of each request is left out."
scene:
  type: table
  from: "krb-tickets-keys, MIT Kerberos 1.21.3: kinit and kvno -e on ws1, the KDC journal on kdc1"
tables:
  "ws1 and the KDC":
    columns: [request, offered, result]
    rows: []
simulate:
  - caption: "Before: kinit offers 8 types, des3 and RC4 among them. The KDC picks aes256-cts-hmac-sha1-96."
    tables: {"ws1 and the KDC": {set: [["kinit (before)", "8, 2 DEPRECATED", "AES TGT"]]}}
  - caption: "After the line on every host: kinit offers the four AES types only."
    tables: {"ws1 and the KDC": {set: [["kinit (after)", "4, all AES", "AES TGT"]]}}
    mark: {"ws1 and the KDC": {"kinit (after)": ok}}
  - caption: "kvno -e arcfour-hmac asks for a service ticket with an RC4 session key. The KDC refuses it, before and after: MIT 1.21 issues none."
    tables: {"ws1 and the KDC": {set: [["kvno -e arcfour-hmac", "RC4 only", "refused"]]}}
    mark: {"ws1 and the KDC": {"kvno -e arcfour-hmac": ok}}
  - caption: "Outcome: the weak types are gone from what every host asks for and accepts, whatever the KDC allows."
```

**Predict.** After the change, how many enctypes will the KDC's journal list for `ws1`'s next `kinit`?

**Task 5.** On each of `kdc1`, `srv1`, `web1` and `ws1`, add the line as the first one of `[libdefaults]`
in `/etc/krb5.conf`. On `kdc1`, restart the KDC so it reads it:

```bash on:kdc1
sed -i 's/^\[libdefaults\]$/[libdefaults]\n    permitted_enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96 aes256-cts-hmac-sha384-192 aes128-cts-hmac-sha256-128/' /etc/krb5.conf
systemctl restart krb5-kdc
```

Run the same `sed` on `srv1`, `web1` and `ws1`. Then, on `ws1`, get alice a new TGT, ask for an RC4 session
key, and read the journal:

```bash on:ws1
su - alice -c 'kdestroy; kinit alice; kvno host/srv1.harbor.test; kvno -e arcfour-hmac host/srv1.harbor.test; klist -e'
```

```bash on:kdc1
journalctl -u krb5-kdc | grep 10.30.0.31 | tail -3
```

- `kvno -e` names the enctype wanted for the session key (MIT kvno docs).

### What happened

Before the change, in a test run, `kvno -e arcfour-hmac` was already refused, and by the KDC:

```text
kvno: KDC has no support for encryption type while getting credentials for host/srv1.harbor.test@HARBOR.TEST
```

```text
Dec 26 00:08:08 kdc1 krb5kdc[450]: TGS_REQ (1 etypes {DEPRECATED:arcfour-hmac(23)}) 10.30.0.31: BAD_ENCRYPTION_TYPE: authtime 1798243427,  alice@HARBOR.TEST for host/srv1.harbor.test@HARBOR.TEST, KDC has no support for encryption type
```

That is MIT 1.21's own default: the KDC issues no RC4 session keys unless `allow_rc4` is set (MIT, Encryption
types). After the line, the same request gets the same refusal, and the new `kinit` offers four enctypes,
not eight (the journal, trimmed after the principal):

```text
Dec 26 00:14:12 kdc1 krb5kdc[4513]: AS_REQ (4 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19)}) 10.30.0.31: NEEDED_PREAUTH: alice@HARBOR.TEST for krbtgt/HARBOR.TEST@HARBOR.TEST, ...
Dec 26 00:14:12 kdc1 krb5kdc[4513]: AS_REQ (4 etypes {aes256-cts-hmac-sha1-96(18), aes128-cts-hmac-sha1-96(17), aes256-cts-hmac-sha384-192(20), aes128-cts-hmac-sha256-128(19)}) 10.30.0.31: ISSUE: authtime 1798244052, ...
```

`4513`, a new process: the KDC was restarted. RC4 was refused as before; what changed is that no host asks
for or accepts the weak types, whatever a KDC allows.

```quiz
question: "Why put permitted_enctypes on the clients too, and not only on kdc1?"
choices:
  - text: "Since 1.18 it is also the default list a client asks for, and a server checks the tickets it accepts against its own"
    correct: true
    why: "krb5.conf(5): servers permit only these types, and default_tkt_enctypes and default_tgs_enctypes follow it."
  - text: "kdc1 reads the clients' krb5.conf files"
    why: "Each host reads its own file only."
  - text: "Without it, clients can't do AES"
    why: "They did AES all along; the line takes the other types away."
```

## Part 7 — A new key for the realm itself

### The idea

Every TGT is locked with the key of `krbtgt/HARBOR.TEST`; whoever has that key can make a TGT for anyone.
MIT also changes it to give TGTs newer enctypes (MIT, Database administration). Rotating the krbtgt key
needs care: a plain change "would invalidate any previously issued TGTs". Using `-keepold` keeps the previous
key so existing TGTs stay valid while new sign-ins receive version 2; once every old TGT has expired,
`purgekeys` removes version 1.

The master key has a rotation of its own (`add_mkey`, `use_mkey`, `update_princ_encryption`, `purge_mkeys`),
which this lab leaves alone.

```show
title: "cpw -randkey -keepold krbtgt/HARBOR.TEST"
text: "Step through the krbtgt key change and what happens to a TGT from before it."
simplifies: "Only the krbtgt key versions are shown."
scene:
  type: table
  from: "krb-tickets-keys, MIT Kerberos 1.21.3: kadmin.local on kdc1, kvno with /tmp/old-cc on ws1"
tables:
  "krbtgt/HARBOR.TEST":
    columns: [moment, key versions, old TGT]
    rows: []
simulate:
  - caption: "Before: one krbtgt key. alice's spare TGT in /tmp/old-cc is locked with it."
    tables: {"krbtgt/HARBOR.TEST": {set: [[before, "1", works]]}}
  - caption: "cpw -randkey -keepold: a new random key, version 2, and version 1 is kept. New TGTs are locked with 2."
    tables: {"krbtgt/HARBOR.TEST": {set: [["after cpw", "1 and 2", works]]}}
    mark: {"krbtgt/HARBOR.TEST": {"after cpw": ok}}
  - caption: "Without -keepold, version 1 would be gone, and every TGT already issued would stop working at once."
    tables: {"krbtgt/HARBOR.TEST": {set: [["without -keepold", "2", refused]]}}
    mark: {"krbtgt/HARBOR.TEST": {"without -keepold": bad}}
  - caption: "Outcome: keep the old key for max_life (10 hours here), then purgekeys removes it."
```

**Predict.** Will alice's spare TGT, issued before the change, still get her a service ticket after it?

**Task 6.** On `kdc1`, give `krbtgt/HARBOR.TEST` a new random key and keep the old one. Then try the spare TGT
on `ws1`:

```bash on:kdc1
kadmin.local -q "cpw -randkey -keepold krbtgt/HARBOR.TEST"
kadmin.local -q "getprinc krbtgt/HARBOR.TEST"
```

```bash on:ws1
KRB5CCNAME=FILE:/tmp/old-cc kvno HTTP/web1.harbor.test
```

- `cpw` is `change_password`.

### What happened

```text
Key for "krbtgt/HARBOR.TEST@HARBOR.TEST" randomized.
```

`getprinc krbtgt/HARBOR.TEST` then lists both versions:

```text
Key: vno 2, aes256-cts-hmac-sha1-96
Key: vno 2, aes128-cts-hmac-sha1-96
Key: vno 1, aes256-cts-hmac-sha1-96
Key: vno 1, aes128-cts-hmac-sha1-96
MKey: vno 1
Attributes: REQUIRES_PRE_AUTH LOCKDOWN_KEYS
```

`LOCKDOWN_KEYS` means its keys can't be extracted through `kadmind` (MIT kadmin docs, `add_principal`). The spare
TGT from Task 1, locked with vno 1, still got a ticket:

```text
HTTP/web1.harbor.test@HARBOR.TEST: kvno = 3
```

After a new `kinit`, `kvno krbtgt/HARBOR.TEST` shows `kvno = 2`. After 10 hours, `purgekeys -keepkvno 2
krbtgt/HARBOR.TEST` would remove version 1.

```quiz
question: "Someone copied the krbtgt key last month. What does rotating it with -keepold do about that?"
choices:
  - text: "New TGTs are locked with a key they don't have; once the old key is purged, their copy is useless"
    correct: true
    why: "-keepold keeps the old version only until purgekeys removes it."
  - text: "Nothing, because -keepold keeps their key forever"
    why: "Only until purgekeys; that is the second half of the rotation."
  - text: "It stops them at once, and every user's TGT too"
    why: "That is a rotation without -keepold: no old TGT works, the copied key included."
```

## Summary

- Every time a principal's key changes, its kvno goes up by one, and each ticket carries the kvno of the
  key that locked it, so a server can hold old and new keys side by side.
- You gave srv1 a new key. The KDC locked every new ticket with the new version at once, and the old
  version stayed in the keytab until you removed it.
- Removing the old key early refuses tickets that are still valid, and the client sees only a plain
  refusal. Wait at least the realm's longest ticket lifetime first.
- Waiting has a cost too: until the old entries are gone, a stolen copy of the old keytab still opens
  tickets.
- The KDC picks a session key's type from what the client offers, what the KDC permits and what keys the
  service has.
- AES-only keys in the KDC are not the whole job: each host has its own list of permitted types, and after
  you set it, no host asked for or accepted the older ones.
- The realm's krbtgt key is changed with the old key kept, so TGTs already issued go on working until they
  expire.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Key version number (kvno) | a number on each long-term key that goes up by one each time the key changes | Key versions |
| Keytab | the file where a server keeps its long-term keys, in one or more versions | Key versions |
| Key rotation | adding a new key beside the old one, waiting for old tickets to expire, then removing the old key | Rotating a key with kadmin |
| Encryption type (enctype) | the type a key is made in; a principal has one key per type | Encryption types |
| Permitted enctypes | the setting that lists the encryption types a host accepts, and what a client asks for | Part 6 — AES only |
| Maximum ticket lifetime | the longest a ticket can live in the realm, ten hours here, and so the time to wait before removing an old key | Part 5 — The ticket that came too early |
| krbtgt key | the realm's own key, which locks every TGT | Part 7 — A new key for the realm itself |

## Verify

```console
labctl check krb-tickets-keys
```

## Security lens

- **A keytab is a password.** Whoever reads `/etc/krb5.keytab` can open every ticket for `srv1`, of every
  kvno it holds. Changing the key after someone with root leaves is how you take that power back, and only
  once the old version is gone from the keytab.
- **Wait, then remove.** Between `ktadd` and `ktremove ... old`, wait at least the realm's `max_life`.
  Removing early refuses valid tickets with a message that names no cause; keeping old keys forever keeps
  the risk you rotated to end.
- **AES only, on every host.** AES keys in the KDC are not enough while clients still offer the old types:
  `permitted_enctypes` on every host makes the rule hold whatever the KDC allows.
- **Passwords off the command line.** `kadmin -w` can show in the process list (MIT); at a keyboard, let it prompt.

## Further consideration

1. alice's spare ticket says `renew until 12/25/26 01:15:31`. Read RFC 4120 §2.3 on renewal: does
   renewing a ticket make the KDC issue a new one, and what would that mean for how long you need to wait?
2. You rotated `krbtgt` with `-keepold`. When exactly may `purgekeys` run, and what breaks if it runs early?
3. How would you find every service keytab in an office that still holds a key version the KDC no longer
   uses? Which command shows the KDC's version, and which the keytab's?

## Reference

- [MIT Kerberos: kadmin and kadmin.local (ktadd, ktremove, getprinc, -w)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/kadmin_local.html)
- [MIT Kerberos: k5srvutil (change, delold)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/admin_commands/k5srvutil.html)
- [MIT Kerberos: klist (-e, -k, -t)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/klist.html)
- [MIT Kerberos: kvno](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kvno.html)
- [MIT Kerberos: kinit (KRB5CCNAME, -c)](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kinit.html)
- [MIT Kerberos: kdc.conf (supported_enctypes, max_life)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/kdc_conf.html)
- [MIT Kerberos: krb5.conf (permitted_enctypes)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html)
- [MIT Kerberos: Database administration (changing the krbtgt key)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/database.html)
- [MIT Kerberos: Encryption types (allow_des3, allow_rc4)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/enctypes.html)
- [RFC 4120: The Kerberos Network Authentication Service (V5)](https://www.rfc-editor.org/rfc/rfc4120.html) — §2.3, §5.2.9
- [RFC 8429: Deprecate Triple-DES (3DES) and RC4 in Kerberos](https://www.rfc-editor.org/rfc/rfc8429.html): dated October 2018 (Introduction)
