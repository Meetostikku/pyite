# A second directory server: replication

## Introduction

**What this lab is about.** `ldap-primer` put the directory in the middle of every sign-in, so one
directory server is one failure away from nobody signing in, cached logins aside. This lab adds a second
server, `ldap2`, that keeps a copy of `ldap1` and answers when `ldap1` is down.

**Where OpenLDAP's replication came from.** Early OpenLDAP replicated with a separate push-only
daemon, slurpd, which its own administrator's guide later called unreliable; `ldap-reading-design`,
"Going deeper: from slurpd to syncrepl", tells that story. Its replacement, syncrepl, is the one this
lab sets up.

**Where this lab fits.** This is the last of the six labs on Harbor's directory in the `id-ldap`
module. It follows `ldap-directory-accounts`; after it, `ldap-troubleshooting` works tickets on the
finished directory.

## Before you start

- `ldap-directory-sudo`: the whole directory as it stands, people, groups and sudo rules, on `ldap1`, and
  both servers reading it through the System Security Services Daemon (SSSD).
- The lab before this one, on accounts over their lifetime: the password policy that ldap1 now enforces.
- `ldap-reading-design`, Decision 6: why a directory needs more than one server, and the words provider
  and consumer.

## Scenario

Every login on Harbor's servers now depends on `ldap1`. The cache carries people who signed in before
through an outage (`ldap-directory-sssd`), but a new joiner, or anyone signing in to a server for the
first time, is stuck until `ldap1` is back. Today `ldap2` becomes a second directory server: a copy of
`ldap1` that keeps itself up to date within a second of every change, and that the servers can use when
`ldap1` is down.

`ldap2` runs slapd with the same database suffix, `dc=harbor,dc=test`, and nothing in it. Its certificate
from the lab's certificate authority (CA) is already in `/etc/pyite/ca`.

**Lab credentials** (lab-local test values): the administrator `cn=admin,dc=harbor,dc=test` /
`Admin-2026`, a new replication account `cn=replicator,ou=services,dc=harbor,dc=test` / `Repl-2026`, and
a new joiner, frank, `Frank-2026`.

> **What's real here.** syncrepl (OpenLDAP's replication), the syncprov overlay (a plug-in on
> the database) and the configuration are OpenLDAP's own, as in
> its Administrator's Guide. A real office would put the two servers in different rooms or sites; here
> they are two containers on one switch.

## Concepts for this lab

### Provider and consumer

OpenLDAP keeps a second server in step with **syncrepl**, built on the Content Synchronization operation of
the Lightweight Directory Access Protocol (LDAP), Request for Comments (RFC) 4533. OpenLDAP 2.4 removed its
predecessor, slurpd, which could easily go out of sync (the Introduction).

One
server, the **provider**, has the data and takes the changes. The other, the **consumer**, connects to it
like any client, binds, and runs one search that keeps track of its state with synchronization cookies, so the consumer can ask for
only what changed since its last sync (OpenLDAP 2.6 Administrator's Guide, §18):

| Phase | What happens |
|---|---|
| refresh | the consumer gets every entry it doesn't have, or that changed since it last synced |
| persist | the search stays open; the provider sends each change down it as it happens |

The type that does both, and the one used here, is `refreshAndPersist`. The provider needs the
**syncprov** overlay, a module that sits on its database, watches every change, and answers the
consumers' searches ([slapo-syncprov(5)](https://www.openldap.org/software/man.cgi?query=slapo-syncprov&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)).

### contextCSN: how far a copy has got

Every change gets a **change sequence number** (CSN): a time stamp to the microsecond, a counter, a
server number and another counter. Each entry keeps the CSN of its last change in `entryCSN`.

The suffix entry, `dc=harbor,dc=test`, keeps the newest of them all in `contextCSN`. Two servers with the
same `contextCSN` hold the same directory; a consumer whose `contextCSN` is older is behind
([slapo-syncprov(5)](https://www.openldap.org/software/man.cgi?query=slapo-syncprov&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)).

### A copy that doesn't take writes

The trade-off of a single writable server is that password changes and new accounts wait until ldap1 is
back. The administrator's guide lists, among the drawbacks of letting several servers accept writes,
that it "breaks the data consistency guarantees of the directory model" (OpenLDAP 2.6 Administrator's
Guide, §18).

`ldap2` is a read-only copy: if it accepted a change, `ldap1` would
never hear of it and the two would differ. `olcUpdateRef` on the consumer names the provider. A client
that sends a write to `ldap2` gets a **referral**, result code 10, with that address, instead of the
change (slapd-config(5)).

## Part 1 — Getting the provider ready

### The idea

`ldap1` has to do three things it doesn't do yet: run syncprov, let a replication account read
everything, passwords included, since `ldap2` must be able to check them, and let that account read more
than the 500 entries a search returns by default (`olcSizeLimit`, slapd-config(5)).

`ldap-directory-protect` Part 5 left `ldap1` with six rules, and the lab on accounts added a seventh. The
replicator must get past all of them: every person's `userPassword`, every branch, every attribute. Writing it into seven `by` lists would
be easy to get wrong.

Instead, one new rule goes **first**: `to * by dn.exact="cn=replicator,…" read by
* break`. For the replicator it decides at once: `read` on everything. For everyone else it ends with
`break`, which tells slapd to go on to the next rule, as if this one hadn't matched (slapd.access(5)), so
the seven older rules decide for them exactly as before.

```show
title: "What the replicator may read"
text: "Step through the new rule {0} for the replicator and for everyone else."
simplifies: "Only two of the seven older rules are drawn; the others behave the same way."
scene:
  type: table
  from: "ldap-directory-replication, OpenLDAP 2.6.10 on ldap1: olcAccess after Task 1"
tables:
  "rules, in order":
    columns: [rule, to, by]
    rows:
      - ["{0} new", "*", "replicator read, * break"]
      - ["{1}", "userPassword in ou=people", "self w, helpdesk =w, anon auth"]
      - ["{5}", "ou=people", "self, sssd, helpdesk read"]
simulate:
  - caption: "The replicator asks for bob's userPassword. {0} matches every entry and attribute, and its first by names the replicator: read. Decided; the hash is sent to ldap2."
    mark: {"rules, in order": {"{0} new": warn}}
  - caption: "cn=sssd asks for bob's userPassword. {0} matches, but cn=sssd isn't the replicator, so by * break: slapd goes on. {1} matches and gives cn=sssd none, as before."
    mark: {"rules, in order": {"{0} new": null, "{1}": bad}}
  - caption: "cn=sssd asks for bob's uidNumber. {0} breaks again, and {5} gives cn=sssd read, as before. Nothing changed for anyone but the replicator."
    mark: {"rules, in order": {"{1}": null, "{5}": ok}}
  - caption: "Outcome: one rule adds one reader, and break keeps the rest intact. The replicator now reads every hash, so its password is as sensitive as the administrator's."
```

**Predict.** What would happen to everyone else's access if rule `{0}` ended with `by * none` instead of
`by * break`?

**Task 1.** On `ws1`, add the replication account. Then on `ldap1`, load syncprov, put it on the
database, change rule `{0}`, lift the replicator's size limit, and index what syncprov searches by:

```bash on:ws1
ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: cn=replicator,ou=services,dc=harbor,dc=test
objectClass: applicationProcess
objectClass: simpleSecurityObject
cn: replicator
description: ldap2 reads every entry, passwords included, to keep its copy; writes nothing
userPassword: unset
LDIF
ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -s Repl-2026 cn=replicator,ou=services,dc=harbor,dc=test
```

```bash on:ldap1
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=module{0},cn=config
changetype: modify
add: olcModuleLoad
olcModuleLoad: syncprov
LDIF
ldapadd -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcOverlay=syncprov,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcSyncProvConfig
olcOverlay: syncprov
olcSpCheckpoint: 100 10
olcSpSessionLog: 100
LDIF
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
add: olcAccess
olcAccess: {0}to * by dn.exact="cn=replicator,ou=services,dc=harbor,dc=test" read by * break
-
replace: olcLimits
olcLimits: dn.exact="cn=replicator,ou=services,dc=harbor,dc=test" size=unlimited time=unlimited
-
add: olcDbIndex
olcDbIndex: entryCSN,entryUUID eq
LDIF
ldapsearch -Q -LLL -o ldif-wrap=no -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s base olcAccess
```

- `add: olcAccess` with the number `{0}` puts the new rule first, and the listing after it shows slapd
  renumbering the others, `{1}` to `{7}`. `-o ldif-wrap=no` prints each rule on one line.
- `olcModuleLoad: syncprov` loads the overlay's code; the `olcOverlay` entry under the database turns it
  on there.
- `olcSpCheckpoint: 100 10` writes `contextCSN` to disk every 100 changes or 10 minutes;
  `olcSpSessionLog: 100` remembers the last 100 changes, so a consumer that was away briefly gets only
  those, not a full comparison ([slapo-syncprov(5)](https://www.openldap.org/software/man.cgi?query=slapo-syncprov&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)).
- `olcLimits` lifts the size and time limits for one distinguished name (DN) (slapd-config(5)).

### What happened

```text
adding new entry "cn=replicator,ou=services,dc=harbor,dc=test"
```

…on `ws1`, and on `ldap1`:

```text
modifying entry "cn=module{0},cn=config"

adding new entry "olcOverlay=syncprov,olcDatabase={1}mdb,cn=config"

modifying entry "olcDatabase={1}mdb,cn=config"

dn: olcDatabase={1}mdb,cn=config
olcAccess: {0}to * by dn.exact="cn=replicator,ou=services,dc=harbor,dc=test" read by * break
olcAccess: {1}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=userPassword by self write by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" =w by anonymous auth by * none
olcAccess: {2}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {3}to attrs=shadowLastChange by self write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {4}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=pwdAccountLockedTime by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {5}to dn.subtree="ou=people,dc=harbor,dc=test" by self read by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" read by * none
olcAccess: {6}to dn.subtree="ou=sudoers,dc=harbor,dc=test" by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {7}to * by users read by * none
```

The new rule is `{0}`, and the seven rules from `ldap-directory-protect` and `ldap-directory-accounts`
follow it unchanged, each one number higher. Each command reported its entry and no error, which for `ldapmodify` and `ldapadd` is the whole report.
The overlay's entry is named `olcOverlay=syncprov`; slapd gives it a number, `{0}syncprov`, when it
stores it.
`ldap1` is now a provider, and nothing has changed for its clients.

```quiz
question: "Why does the replicator get read on userPassword, which even SSSD's account doesn't have?"
choices:
  - text: "Replication needs write access to the provider"
    why: "The consumer only reads from the provider; it never writes to it."
  - text: "ldap2 must hold the password hashes itself, to check binds when ldap1 is down"
    correct: true
    why: "SSSD binds to whichever server answers; ldap2 can only check a password whose hash it has."
  - text: "It doesn't need it; syncprov copies passwords whatever the rules say"
    why: "The consumer gets exactly what its bind DN may read."
```

## Part 2 — The consumer

### The idea

On `ldap2`, `olcSyncrepl` says where the provider is, how to bind, what to copy, and how to protect the
connection with Transport Layer Security (TLS). Then slapd does the rest by itself, and keeps doing it.

```show
title: "ldap2 catches up, then listens"
text: "Step through syncrepl's refresh and persist phases between ldap2 and ldap1."
simplifies: "The refresh sends the entries one message each; they are drawn as one."
scene:
  type: ladder
  from: "ldap-directory-replication, OpenLDAP 2.6.10: olcSyncrepl rid=001 on ldap2, syncprov on ldap1"
  parties: [{ldap2: "ldap2 (consumer)"}, {ldap1: "ldap1 (provider)"}]
simulate:
  - caption: "ldap2 connects to ldap1:389, does StartTLS (starttls=critical: no TLS, no replication), checks ldap1's certificate, and binds as cn=replicator."
    send: [{from: ldap2, to: ldap1, label: "StartTLS, bind cn=replicator"}, {from: ldap1, to: ldap2, label: "success (0)"}]
  - caption: "It searches dc=harbor,dc=test with the Sync request control, mode refreshAndPersist. It has no contextCSN: it wants everything."
    send: [{from: ldap2, to: ldap1, label: "search + Sync refreshAndPersist"}]
  - caption: "Refresh: syncprov sends every entry, then a message that the refresh is done, with ldap1's contextCSN."
    send: [{from: ldap1, to: ldap2, label: "entries, then refreshDone"}]
    mark: {ldap2: "contextCSN = ldap1's"}
  - caption: "Persist: the search stays open. Nothing more crosses until something changes on ldap1."
    mark: {ldap1: "search open"}
  - caption: "Outcome: ldap2 is a full copy and stays one. If the connection breaks, retry= makes ldap2 reconnect, and it fetches only what it missed."
```

**Predict.** Right after `ldap2` restarts, will its `contextCSN` be equal to `ldap1`'s, older, or
missing?

**Task 2.** On `ldap2`, add the sudo schema and load the `ppolicy` module (its copy needs every class `ldap1`
uses, and the policy entries of `ldap-directory-accounts` are `pwdPolicy` entries), turn on TLS and the
same `olcSecurity`, and configure the consumer. Then compare `contextCSN` on the two servers:

```bash on:ldap2
ldapadd -Q -Y EXTERNAL -H ldapi:/// -f /etc/ldap/schema/sudo.ldif
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=module{0},cn=config
changetype: modify
add: olcModuleLoad
olcModuleLoad: ppolicy
LDIF
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=config
changetype: modify
add: olcTLSCACertificateFile
olcTLSCACertificateFile: /etc/pyite/ca/ca.crt
-
add: olcTLSCertificateFile
olcTLSCertificateFile: /etc/pyite/ca/ldap2.harbor.test.crt
-
add: olcTLSCertificateKeyFile
olcTLSCertificateKeyFile: /etc/pyite/ca/ldap2.harbor.test.key
-
replace: olcSecurity
olcSecurity: simple_bind=128
LDIF
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
add: olcSyncrepl
olcSyncrepl: rid=001 provider=ldap://ldap1.harbor.test bindmethod=simple binddn="cn=replicator,ou=services,dc=harbor,dc=test" credentials=Repl-2026 searchbase="dc=harbor,dc=test" type=refreshAndPersist retry="5 5 60 +" starttls=critical tls_reqcert=demand tls_cacert=/etc/pyite/ca/ca.crt
-
add: olcUpdateRef
olcUpdateRef: ldap://ldap1.harbor.test
-
add: olcDbIndex
olcDbIndex: entryCSN,entryUUID eq
-
replace: olcAccess
olcAccess: {0}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=userPassword by self write by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" =w by anonymous auth by * none
olcAccess: {1}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {2}to attrs=shadowLastChange by self write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {3}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=pwdAccountLockedTime by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {4}to dn.subtree="ou=people,dc=harbor,dc=test" by self read by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" read by * none
olcAccess: {5}to dn.subtree="ou=sudoers,dc=harbor,dc=test" by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {6}to * by users read by * none
LDIF
sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"|' /etc/default/slapd
systemctl restart slapd
```

Then compare from `ws1`, which trusts the lab CA, reading each server's suffix entry as the sssd account:

```bash on:ws1
for h in ldap1 ldap2; do
  echo "$h: $(ldapsearch -LLL -x -ZZ -H ldap://$h.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 -b dc=harbor,dc=test -s base contextCSN | grep contextCSN)"
done
```

The `olcSyncrepl` value, one setting at a time (slapd-config(5)):

| Setting | Means |
|---|---|
| `rid=001` | this consumer's number on `ldap2`, three digits |
| `provider=ldap://ldap1.harbor.test` | where to copy from |
| `bindmethod=simple binddn=… credentials=…` | bind as the replicator, with its password |
| `searchbase="dc=harbor,dc=test"` | copy the whole tree |
| `type=refreshAndPersist` | catch up, then keep the search open |
| `retry="5 5 60 +"` | if the provider is gone, retry every 5 s, 5 times, then every 60 s for ever |
| `starttls=critical` | StartTLS, and don't replicate if it fails |
| `tls_reqcert=demand tls_cacert=…` | check `ldap1`'s certificate against the lab CA |

`ldap2` gets the same access rules as `ldap1`, without the replicator's, and the same `simple_bind=128`:
a copy that is easier to read than the original would be the way in. `cn=config` isn't replicated, so
each server's rules are set on that server. Only the module is loaded on `ldap2`, not the `ppolicy`
overlay: it brings the policy's schema, and the lockout state stays `ldap1`'s business
(slapo-ppolicy(5) explains why lockout and replication need care).

### What happened

```text
ldap1: contextCSN: 20261225064833.855491Z#000000#000#000000
ldap2: contextCSN: 20261225064833.855491Z#000000#000#000000
```

The two `contextCSN` values are equal: `ldap2` holds everything `ldap1` holds, the people, groups,
services and sudo rules, and the password hashes. Your values differ: each is the time of the newest
change.

```quiz
question: "ldap1's contextCSN is 20261223101501.123456Z#000000#000#000000 and ldap2's is 20261223094000.000000Z#000000#000#000000. What does that tell you?"
choices:
  - text: "ldap2 is ahead: it has changes ldap1 doesn't"
    why: "ldap2's time is earlier. And a read-only consumer can't have changes of its own."
  - text: "ldap2 is behind: changes made on ldap1 since 09:40 haven't reached it"
    correct: true
    why: "contextCSN is the newest change a server has; an older value means it is missing the later ones."
  - text: "Nothing: contextCSN differs on every server"
    why: "Equal contextCSN is how you tell two copies are in step."
```

## Part 3 — A change arrives, and a write is sent back

### The idea

Persist means a change on `ldap1` is on `ldap2` almost at once. And a write sent to `ldap2` by mistake is
sent back, with directions.

```show
title: "frank joins, and someone writes to the wrong server"
text: "Step through frank's entry reaching ldap2, then an attempt to change it on ldap2."
simplifies: "frank's entry, his group change and his password are three changes; drawn as one."
scene:
  type: ladder
  from: "ldap-directory-replication, OpenLDAP 2.6.10: ldapadd on ldap1, ldapmodify on ldap2, from ws1"
  parties: [{ws1: "ws1"}, {ldap1: "ldap1"}, {ldap2: "ldap2"}]
simulate:
  - caption: "On ws1, the administrator adds frank to ldap1. ldap1 stores him with a new entryCSN."
    send: [{from: ws1, to: ldap1, label: "addRequest uid=frank"}, {from: ldap1, to: ws1, label: "success (0)"}]
  - caption: "syncprov sends the new entry down ldap2's open search. ldap2 stores it and moves its contextCSN on."
    send: [{from: ldap1, to: ldap2, label: "Sync: add uid=frank"}]
    mark: {ldap2: "frank arrived"}
  - caption: "Now someone sends a change for frank to ldap2."
    send: [{from: ws1, to: ldap2, label: "modifyRequest uid=frank"}]
  - caption: "ldap2 doesn't apply it. It answers with a referral to ldap1, from olcUpdateRef."
    send: [{from: ldap2, to: ws1, label: "referral (10): ldap://ldap1"}]
    mark: {ldap2: "read-only"}
```

**Predict.** How long after `ldapadd` finishes on `ldap1` will frank be on `ldap2`: a second, a minute, or
at `olcSpCheckpoint`'s 10 minutes?

**Task 3.** On `ws1`, add frank to `ldap1`, put him in `ops` and set his password. Then look for him on
`ldap2`, and try to change his shell there:

```bash on:ws1
ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: uid=frank,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: frank
cn: Frank Osei
sn: Osei
givenName: Frank
mail: frank@harbor.test
departmentNumber: ops
uidNumber: 10006
gidNumber: 20002
homeDirectory: /home/frank
loginShell: /bin/bash
LDIF
ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: cn=ops,ou=groups,dc=harbor,dc=test
changetype: modify
add: memberUid
memberUid: frank
LDIF
ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -s Frank-2026 uid=frank,ou=people,dc=harbor,dc=test
ldapwhoami -x -ZZ -H ldap://ldap2.harbor.test -D uid=frank,ou=people,dc=harbor,dc=test -w Frank-2026
printf 'dn: uid=frank,ou=people,dc=harbor,dc=test\nchangetype: modify\nreplace: loginShell\nloginShell: /bin/sh\n' | \
  ldapmodify -x -ZZ -H ldap://ldap2.harbor.test -D uid=frank,ou=people,dc=harbor,dc=test -w Frank-2026
```

- `ldapwhoami` against `ldap2` with frank's password checks two things at once: his entry is there, and
  so is his password hash.
- frank sends the change himself. The administrator can't sign in to `ldap2` at all: `cn=admin` is
  not an entry but `ldap1`'s `olcRootDN`, with its password in `ldap1`'s `cn=config`, and `ldap2`'s
  configuration has no password for it.
- By default, `ldapmodify` doesn't follow a referral; it prints it (`-C` would follow it).

### What happened

```text
dn:uid=frank,ou=people,dc=harbor,dc=test
modifying entry "uid=frank,ou=people,dc=harbor,dc=test"
ldap_modify: Referral (10)
	referrals:
		ldap://ldap1.harbor.test/uid=frank,ou=people,dc=harbor,dc=test
```

frank could bind on `ldap2` straight away: entry, group and password had all arrived. The change sent
to `ldap2` came back as `Referral (10)`, naming `ldap://ldap1.harbor.test` and frank's DN. The change wasn't made
anywhere. Repeat it against `ldap1` and it reaches `ldap2` a moment later.

```quiz
question: "An application sends a change to ldap2 and gets Referral (10). What should it do?"
choices:
  - text: "Retry on ldap2 until it accepts the change"
    why: "ldap2 never takes changes while it is a consumer; retrying won't help."
  - text: "Send the change to the server the referral names, ldap1; it reaches ldap2 by replication"
    correct: true
    why: "That is what a referral is for: the address of the server that can do it."
  - text: "Nothing: ldap2 queued the change for ldap1"
    why: "A consumer with olcUpdateRef doesn't queue or forward; it answers with the referral."
```

## Part 4 — The servers use both

### The idea

A second copy only helps if the servers know about it. `ldap_uri` takes a list: SSSD uses the first server
that answers, and moves to the next when one doesn't (the FAILOVER section of sssd-ldap(5)).

```show
title: "srv1 looks up frank with ldap1 out of reach"
text: "Step through a lookup that ldap1's absence would have broken in ldap-directory-sssd."
simplifies: "SSSD's timeouts are shortened."
scene:
  type: ladder
  from: "ldap-directory-replication, SSSD 2.10.1 on srv1 with ldap1 and ldap2 in ldap_uri"
  parties: [{srv1: "SSSD (srv1)"}, {ldap1: "ldap1"}, {ldap2: "ldap2"}]
simulate:
  - caption: "id frank on srv1: frank was never looked up here, so nothing is cached. SSSD tries the first server in ldap_uri."
    send: [{from: srv1, to: ldap1, label: "TCP SYN :389"}]
  - caption: "srv1 can't reach ldap1. SSSD marks ldap1 as not working and moves to the next server."
    mark: {ldap1: {text: "unreachable", tone: bad}}
  - caption: "StartTLS to ldap2, whose certificate the lab CA signed for ldap2.harbor.test, bind as cn=sssd, search for frank."
    send: [{from: srv1, to: ldap2, label: "StartTLS, bind, search (uid=frank)"}]
  - caption: "ldap2 has frank, replicated in Task 3: uidNumber 10006, group ops. srv1 has its answer, with ldap1 gone."
    send: [{from: ldap2, to: srv1, label: "searchResEntry uid=frank"}]
    mark: {ldap2: {text: "answered", tone: ok}}
```

**Predict.** With only `ldap1` in `ldap_uri`, as now, what does `id frank` on `srv1` give while
`ldap1` is out of reach?

**Task 4.** On `srv1`, try it with one server listed, then list both and try again. Then list both on
`srv2` too:

```bash on:srv1
ip route add prohibit 10.20.0.11/32
id frank
ip route del prohibit 10.20.0.11/32
sed -i 's|^ldap_uri = .*|ldap_uri = ldap://ldap1.harbor.test, ldap://ldap2.harbor.test|' /etc/sssd/sssd.conf
systemctl restart sssd
ip route add prohibit 10.20.0.11/32
id frank
ip route del prohibit 10.20.0.11/32
```

```bash on:srv2
sed -i 's|^ldap_uri = .*|ldap_uri = ldap://ldap1.harbor.test, ldap://ldap2.harbor.test|' /etc/sssd/sssd.conf
systemctl restart sssd
```

### What happened

```text
id: ‘frank’: no such user
uid=10006(frank) gid=20002(ops) groups=20002(ops)
```

With one server, `id frank` found no such user: SSSD was offline, and frank wasn't in its cache. With
both, the same lookup was answered by `ldap2`, and frank, who had never been near `srv1`, could have
signed in.

`sssctl domain-status` asks SSSD which server it is using. It goes through SSSD's InfoPipe responder,
which D-Bus starts when it is asked (`sssd-ifp.service`), so it needs no change to `services`. Ask it
with `ldap1` out of reach:

```bash on:srv1
ip route add prohibit 10.20.0.11/32
sss_cache -u frank
getent passwd frank
sssctl domain-status harbor
ip route del prohibit 10.20.0.11/32
```

```text
frank:*:10006:20002:Frank Osei:/home/frank:/bin/bash
Online status: Online

Active servers:
LDAP: ldap2.harbor.test

Discovered LDAP servers:
- ldap1.harbor.test
- ldap2.harbor.test
```

- `sss_cache -u frank` marks frank's cached entry as out of date, so `getent` has to ask a server.
- `Active servers` is the one SSSD is connected to now: `ldap2`. `Discovered LDAP servers` is the list
  from `ldap_uri`, in its order.
- Both servers in `ldap_uri` are primary servers, listed in order of preference. SSSD stays on the one
  that answers: 35 seconds after the route to `ldap1` was gone again, `--active-server` still said
  `ldap2.harbor.test`. Only a server in `ldap_backup_uri` is left again for a primary one, after 31
  seconds (sssd-ldap(5), FAILOVER; `failover_primary_timeout` in [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)).

```quiz
question: "With ldap_uri listing ldap1 and ldap2 and ldap1 down, frank signs in to srv1 for the first time. Which server checks his password?"
choices:
  - text: "None: new users can't sign in while ldap1 is down"
    why: "That was true with one server. ldap2 now answers."
  - text: "ldap2, with the password hash it got from ldap1 by replication"
    correct: true
    why: "SSSD binds as frank to the server that answers, and ldap2 has his hash."
  - text: "srv1, from SSSD's cache"
    why: "frank has never signed in to srv1, so there is nothing cached for him."
```

## Part 5 — A copy is not a backup

### The idea

`ldap2` copies every change within a second, mistakes included: delete a branch on `ldap1`, and it is gone
from `ldap2` too. A backup is a copy that doesn't follow the original, kept somewhere else, and tested.

OpenLDAP's tool for it is `slapcat`: it writes a database out as LDAP Data Interchange Format (LDIF), every entry with its operational
attributes (`entryUUID`, `entryCSN`, `createTimestamp` …), and its output is what `slapadd` loads back
([slapcat(8)](https://www.openldap.org/software/man.cgi?query=slapcat&sektion=8&apropos=0&manpath=OpenLDAP+2.6-Release), slapadd(8)). Two databases make one server, so a backup is two files:

| Command | Writes | Holds |
|---|---|---|
| `slapcat -n0 -l config.ldif` | database 0, `cn=config` | the schemas, the databases, the access rules, the TLS settings, the root DN's hashed password |
| `slapcat -n1 -l data.ldif` | database 1, `dc=harbor,dc=test` | every entry, with the password hashes |

With the `mdb` backend "it is always safe to run slapcat" while slapd runs ([slapcat(8)](https://www.openldap.org/software/man.cgi?query=slapcat&sektion=8&apropos=0&manpath=OpenLDAP+2.6-Release)), so a backup
needs no outage. The Lightning Memory-Mapped Database (LMDB) library under mdb is built so that "readers do not block writers, writers do not block
readers" (Symas LMDB page).

The administrator's guide adds a caution: if an application makes several
LDAP operations that form one logical change, a dump taken at the same time may catch it half done
(OpenLDAP 2.6 Administrator's Guide, "Maintenance"). Both files are as secret as the server
itself.

Restoring comes in two sizes. A whole server is rebuilt offline: stop slapd, empty the database, `slapadd`
both files, start it ([slapadd(8)](https://www.openldap.org/software/man.cgi?query=slapadd&sektion=8&apropos=0&manpath=OpenLDAP+2.6-Release)).

A few entries deleted by mistake go back online, with `ldapadd`, from
the lines of `data.ldif` that hold them. slapcat's output isn't made for `ldapadd` as it is: its
operational attributes are ones no client may write, so they come out first, and the parent must come
before its children (slapcat(8)). The restored entries are new to slapd, so they get a new `entryUUID`.

```show
title: "ou=sudoers is deleted by mistake"
text: "Step through a backup, a mistaken delete that replication copies at once, and a restore from the backup."
simplifies: "The two rules under ou=sudoers are drawn as one entry."
scene:
  type: table
  from: "ldap-directory-replication, OpenLDAP 2.6.10: slapcat, ldapdelete -r and ldapadd on ldap1"
tables:
  "where are the sudo rules?":
    columns: [where, rules]
    rows:
      - [ldap1, "2"]
      - [ldap2, "2"]
      - [data.ldif, ""]
simulate:
  - caption: "slapcat writes ldap1's data to data.ldif: every entry, the two rules included."
    tables: {"where are the sudo rules?": {set: [[data.ldif, "2 (backup)"]]}}
    mark: {"where are the sudo rules?": {data.ldif: ok}}
  - caption: "An administrator deletes ou=sudoers and both rules on ldap1, meaning to delete something else."
    tables: {"where are the sudo rules?": {set: [[ldap1, "0"]]}}
    mark: {"where are the sudo rules?": {ldap1: bad}}
  - caption: "syncprov sends the deletes down ldap2's open search. Within a second ldap2 has none either: the copy copied the mistake."
    tables: {"where are the sudo rules?": {set: [[ldap2, "0"]]}}
    mark: {"where are the sudo rules?": {ldap2: bad}}
  - caption: "The three entries are taken from data.ldif and added again on ldap1. Replication takes them to ldap2."
    tables: {"where are the sudo rules?": {set: [[ldap1, "2 (restored)"], [ldap2, "2 (replicated)"]]}}
    mark: {"where are the sudo rules?": {ldap1: ok, ldap2: ok}}
```

**Predict.** After the delete, is there anything on `ldap2` you could restore the rules from?

**Task 5.** On `ldap1`, back up both databases. On `ws1`, delete `ou=sudoers` (the mistake), and look
for the rules on `ldap2`. Then restore the branch on `ldap1` from the backup, and check both servers:

Back up both databases on `ldap1`. `-n` picks the database by number (0 is always `cn=config`), and `-l`
names the file to write:

```bash on:ldap1
mkdir -p /root/backup
slapcat -n0 -l /root/backup/config.ldif
slapcat -n1 -l /root/backup/data.ldif
grep -c '^dn:' /root/backup/config.ldif /root/backup/data.ldif
awk '/^dn: cn=ops-admins,/,/^$/' /root/backup/data.ldif
```

`awk '/A/,/B/'` prints from a line matching A to the next matching B, here one entry up to its blank line.

Now the mistake. On `ws1`, `ldapdelete -r` deletes an entry and everything under it. Then ask `ldap2` for
sudo rules:

```bash on:ws1
ldapdelete -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -r ou=sudoers,dc=harbor,dc=test; echo "exit $?"
ldapsearch -LLL -x -ZZ -H ldap://ldap2.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 \
  -b dc=harbor,dc=test '(objectClass=sudoRole)' dn; echo "exit $?"
```

Restore the branch on `ldap1` from `data.ldif`: take its three entries, leave out the operational
attributes slapd writes itself, and add the rest as the administrator. `LDAPTLS_CACERT` tells the LDAP
tools on `ldap1` which CA to trust for StartTLS:

```bash on:ldap1
awk '/^dn: .*ou=sudoers,dc=harbor,dc=test$/,/^$/' /root/backup/data.ldif \
  | grep -vE '^(entryUUID|entryCSN|creatorsName|createTimestamp|modifiersName|modifyTimestamp|structuralObjectClass):' \
  > /root/backup/sudoers.ldif
grep '^dn:' /root/backup/sudoers.ldif
LDAPTLS_CACERT=/etc/pyite/ca/ca.crt ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -f /root/backup/sudoers.ldif
```

And check both servers from `ws1`:

```bash on:ws1
for h in ldap1 ldap2; do ldapsearch -LLL -x -ZZ -H ldap://$h.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 \
  -b ou=sudoers,dc=harbor,dc=test '(objectClass=sudoRole)' dn entryUUID; done
```

### What happened

The backup, on `ldap1` (your `entryUUID` and times differ):

```text
/root/backup/config.ldif:18
/root/backup/data.ldif:21
dn: cn=ops-admins,ou=sudoers,dc=harbor,dc=test
objectClass: sudoRole
cn: ops-admins
description: the ops team: every command, on every server
sudoUser: %ops
sudoHost: ALL
sudoRunAsUser: ALL
sudoCommand: ALL
structuralObjectClass: sudoRole
entryUUID: adb732e2-94ff-1041-8c34-c13d423c05ca
creatorsName: cn=admin,dc=harbor,dc=test
createTimestamp: 20261225223841Z
entryCSN: 20261225223841.322840Z#000000#000#000000
modifiersName: cn=admin,dc=harbor,dc=test
modifyTimestamp: 20261225223841Z
```

The delete, and `ldap2` a moment later:

```text
exit 0
exit 0
```

The restore:

```text
dn: ou=sudoers,dc=harbor,dc=test
dn: cn=ops-admins,ou=sudoers,dc=harbor,dc=test
dn: cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test
adding new entry "ou=sudoers,dc=harbor,dc=test"

adding new entry "cn=ops-admins,ou=sudoers,dc=harbor,dc=test"

adding new entry "cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test"
```

Both servers afterwards:

```text
dn: cn=ops-admins,ou=sudoers,dc=harbor,dc=test
entryUUID: 13daf232-9507-1041-8c4b-c13d423c05ca

dn: cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test
entryUUID: 13dc1662-9507-1041-8c4c-c13d423c05ca

dn: cn=ops-admins,ou=sudoers,dc=harbor,dc=test
entryUUID: 13daf232-9507-1041-8c4b-c13d423c05ca

dn: cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test
entryUUID: 13dc1662-9507-1041-8c4c-c13d423c05ca
```

- The backup holds every entry with the attributes slapd keeps for itself: `entryUUID`, `entryCSN`,
  who made it and when. `config.ldif` holds the schemas, the overlays and the access rules too.
- `ldap2`'s search for sudo rules, two seconds after the delete, returns nothing, with exit 0: the
  delete had already been copied. A second server is no protection against a mistake.
- `ldapadd` from the stripped lines restores all three entries, parent first, because `slapcat` wrote
  them in that order.
- The restored rules are the same rules with new `entryUUID`s: to slapd they are new entries. Both
  servers show the same new values, so replication copied the restore as it copied the delete. That
  difference from the backup is what the check looks for.
- Added as `slapcat` wrote them, even with the Relax Rules control (`ldapadd -e relax`), the lines stop
  at the first entry with `Constraint violation (19)`: `structuralObjectClass` is a "no-user-modification
  attribute", one no client may write. That is why the `grep -v` comes first.

A whole server is restored with `slapadd` instead, while slapd is stopped: `slapadd -n0 -F <dir> -l
config.ldif` builds `cn=config` in an empty configuration directory, then `slapadd -n1 -F <dir> -l
data.ldif` loads the entries ([slapadd(8)](https://www.openldap.org/software/man.cgi?query=slapadd&sektion=8&apropos=0&manpath=OpenLDAP+2.6-Release)). Test the files that way before you need them: into a scratch
directory, with `-u` for a dry run of the data, both commands load these two files without an error:

```bash on:ldap1
mkdir -p /tmp/rt && slapadd -n0 -F /tmp/rt -l /root/backup/config.ldif; echo "cfg $?"
slapadd -u -n1 -F /tmp/rt -l /root/backup/data.ldif; echo "data $?"; rm -rf /tmp/rt
```

```text
cfg 0
data 0
```

```quiz
question: "ldap2 replicates ldap1 within a second. Why is it not a backup?"
choices:
  - text: "It is a backup, as long as it is in another room"
    why: "Another room helps against fire, not against a mistake: the mistake arrives on ldap2 a second later."
  - text: "It copies every change, the mistaken delete too; a backup is a copy that doesn't follow the original"
    correct: true
    why: "Replication is for availability. A backup is a point in time you can go back to."
  - text: "ldap2 doesn't hold the password hashes"
    why: "It does: the replicator reads them so that ldap2 can check binds."
```

## Summary

- You turned ldap2 into a consumer: it binds to ldap1 like any client, catches up, and keeps one search open so that each change arrives as it happens.
- The provider needs an overlay that watches every change, and a replication account that may read everything, password hashes included, because ldap2 must be able to check passwords.
- One new access rule at the top lets the replicator read everything and passes everyone else on to the older rules, which decide as before.
- Equal context CSNs on two servers mean they hold the same directory; an older one means that copy is behind.
- The copy takes no writes: a change sent to ldap2 came back as a referral naming ldap1, and was made nowhere.
- With both servers listed in SSSD, srv1 found frank through ldap2 while ldap1 was out of reach; with one listed, frank didn't exist.
- A copy is not a backup: the mistaken delete reached ldap2 at once, and you restored the branch from a dump taken before it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Provider | the server that has the data and takes the changes | Provider and consumer |
| Consumer | the server that connects to the provider like a client and searches it to keep a copy | Provider and consumer |
| Refresh and persist | the two phases of replication: catch up first, then receive each change as it happens | Provider and consumer |
| Change sequence number (CSN) | a time stamp to the microsecond, with counters and a server number, given to every change | contextCSN: how far a copy has got |
| Context CSN | the newest change sequence number of all, kept on the suffix entry | contextCSN: how far a copy has got |
| Referral | result code 10: the address of the server to send the change to, instead of the change | A copy that doesn't take writes |
| Replication account | the account the consumer binds as, which may read every entry and every password hash | Part 1 — Getting the provider ready |
| Failover | SSSD's move to the next server in its list when one doesn't answer | Part 4 — The servers use both |
| Backup | a copy that doesn't follow the original, kept somewhere else, and tested | Part 5 — A copy is not a backup |

## Verify

```console
labctl check ldap-directory-replication
```

## Security lens

- **Every copy is the directory.** `ldap2` holds every password hash. It needs the same TLS, the same
  `olcSecurity`, the same access rules and the same care as `ldap1`.
- **The replicator is a key to all the hashes.** Use it only for replication, and only over TLS
  (`starttls=critical`). Its password is in `ldap2`'s `cn=config`, readable only by root on `ldap2`.
- **Read-only consumers keep one truth.** Writes go to one place; referrals send the rest there. Setups
  where every server takes writes exist (multi-provider, below), and they need their clocks and server
  numbers right.
- **Check the copies.** Comparing `contextCSN` is the simplest health check. A consumer that silently
  stops replicating answers with old data, which can mean a person removed from a group is still in it
  there.

## Further consideration

1. `ldap1` is down for a day, and the helpdesk needs to reset a password. Where can it be done? What
   would OpenLDAP's multi-provider replication change (Administrator's Guide §18.3.4), and what new
   problems would it bring?
2. Task 5 restored three entries online. Write the steps to rebuild `ldap1` from both files after its
   disk dies, and say what `ldap2` should do while `ldap1` is being rebuilt.
3. The consumer's search is open all the time. What does `retry="5 5 60 +"` do when `ldap1` comes back
   after a reboot, and how does `olcSpSessionLog` keep that catch-up small?

## Reference

- [RFC 4533: The LDAP Content Synchronization Operation](https://www.rfc-editor.org/rfc/rfc4533.html)
- [OpenLDAP 2.6 Administrator's Guide, §18: Replication](https://www.openldap.org/doc/admin26/replication.html)
- [slapo-syncprov(5)](https://www.openldap.org/software/man.cgi?query=slapo-syncprov&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [slapd-config(5): olcSyncrepl, olcUpdateRef, olcLimits](https://www.openldap.org/software/man.cgi?query=slapd-config&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [OpenLDAP 2.6 Administrator's Guide, Maintenance](https://www.openldap.org/doc/admin26/maintenance.html):
  backups with slapcat
- [Symas LMDB](https://www.symas.com/mdb): MVCC, readers and writers
- [slapcat(8)](https://www.openldap.org/software/man.cgi?query=slapcat&sektion=8&apropos=0&manpath=OpenLDAP+2.6-Release)
  and [slapadd(8)](https://www.openldap.org/software/man.cgi?query=slapadd&sektion=8&apropos=0&manpath=OpenLDAP+2.6-Release)
- [sssd-ldap(5): ldap_uri](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)
- [sssd-ldap(5): FAILOVER](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html), and
  [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): `failover_primary_timeout`
- [sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html): `domain-status`
