# Building the directory tree

## Introduction

**What this lab is about.** `ldap-primer` told where the Lightweight Directory Access Protocol (LDAP)
came from and how a client and a directory talk, and `ldap-reading-design` made the decisions a new
directory needs. This lab puts them to work: you load one office's people and groups into an empty
OpenLDAP server, search them the way servers will, and handle a leaver.

**Where slapd's configuration came from.** Early OpenLDAP servers read a static text file (slapd.conf) at startup. OpenLDAP 2.3 and later moved to a
dynamic runtime configuration engine, which the administrator's guide says allows all of slapd's
configuration options to be changed on the fly, generally without a server restart (OpenLDAP 2.6
Administrator's Guide, "Configuring slapd"). That is why, in this lab, slapd's own settings are
entries you read with the same tools as the people and groups.

**Where it's used today.** OpenLDAP is still maintained: its project page offers a Long Term
Support release in the 2.6 series ([OpenLDAP](https://www.openldap.org/)), the series of the `slapd`
package Debian 13 ships and this lab runs
([Debian, slapd in trixie](https://packages.debian.org/trixie/slapd)). The System Security Services Daemon (SSSD), the client the later labs
use, names OpenLDAP among the directory servers it is the client of
([SSSD documentation](https://sssd.io/docs/introduction.html)).

**Where this lab fits.** This is the first hands-on lab of the `id-ldap` module and the first of six
labs on one office's directory. Each starts where the one before left off: next,
`ldap-directory-protect` encrypts the conversation and closes the directory to anonymous readers.

## Before you start

- `ldap-reading-design`: the tree's shape, object classes, filters and scopes, which this lab puts to work.
- `users-reading-directory` Step 2: entries, distinguished names (DNs), attributes and the LDAP Data
  Interchange Format (LDIF).
- The first lesson of this module, the identity map: what a bind and a result code are.

## Scenario

Harbor Logistics has bought nothing and installed one thing: OpenLDAP's server, `slapd`, on `ldap1`. OpenLDAP
speaks the Lightweight Directory Access Protocol (LDAP). Its
database for `dc=harbor,dc=test` is empty. Human Resources (HR) has exported the office's people and groups as LDIF files,
which are on the administrator's workstation `ws1` in `/root/ldif`. Your job today is to load them, check
that the directory answers the questions the servers will ask it, and deal with Erin, who left on Friday.

| Node | Platform | Role | Address |
|---|---|---|---|
| `ldap1` | Debian 13, OpenLDAP 2.6.10 (`slapd`) | the directory server | 10.20.0.11 (`ldap1.harbor.test`) |
| `ldap2` | Debian 13, OpenLDAP 2.6.10 | the second directory server, empty until `ldap-directory-replication` | 10.20.0.12 |
| `srv1`, `srv2` | Debian 13, SSSD (System Security Services Daemon) 2.10.1 | servers that use the directory from `ldap-directory-sssd` on | 10.20.0.21, 10.20.0.22 |
| `ws1` | Debian 13, `ldap-utils` | the administrator's workstation, where you run the LDAP tools | 10.20.0.31 |
| `sw1` | Linux bridge | the office switch | none |

**Lab credentials** (lab-local test values, never real ones): the directory's administrator is
`cn=admin,dc=harbor,dc=test` with password `Admin-2026`. In Task 2 you give each person the password
`<Name>-2026`, such as `Alice-2026`. They are written here and in the lab's own files only.

> **What's real here.** slapd, its configuration database and the LDAP tools are Debian's own packages, and
> they behave as on any Debian server. The nodes are containers on the lab's virtual machine (VM), joined by
> one switch; to LDAP they are separate computers. The names `ldap1.harbor.test` and so on are in each
> node's `/etc/hosts`, because the office's Domain Name System (DNS) server comes only in the Kerberos
> module. Today everything crosses the local area network (LAN) **unencrypted**, including the administrator's password: you fix that in the next lab,
> `ldap-directory-protect`, after seeing it in a capture, with Transport Layer Security (TLS).

## Concepts for this lab

### Two databases in one server

slapd keeps its own configuration in a database, so that an administrator can change it while the server runs
(the Introduction tells what came before). That makes two kinds of database, and both are read and changed with
LDAP itself:

- **`cn=config`**, slapd's own configuration: which databases it serves, the schemas it knows, its access
  rules, its TLS certificate. Changes take effect at once, with no restart ([slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)). The old way,
  a text file `slapd.conf` read at start, still works but is deprecated and is not what Debian sets up.
- **The data**, here a database of OpenLDAP's `mdb` backend, the Memory-Mapped Database ([slapd-mdb(5)](https://www.openldap.org/software/man.cgi?query=slapd-mdb&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)), whose suffix is `dc=harbor,dc=test`. It holds the
  people and groups. The administrator's guide calls this Lightning Memory-Mapped Database (LMDB)
  backend the recommended primary backend; it replaces the older Berkeley database backends, uses no
  caching, and requires no tuning (OpenLDAP 2.6 Administrator's Guide, "Backends").

On `ldap1`, root reads and changes `cn=config` through a Unix socket, `ldapi:///`, with the EXTERNAL
mechanism of the Simple Authentication and Security Layer (SASL): slapd asks the kernel which user is on the other end of the socket and lets root (user number
0) in. No password is involved, and the socket can't be reached from the network.

### The tools and their options

The tools you use are `ldapsearch`, `ldapadd`, `ldapmodify`, `ldapdelete`, `ldappasswd` and `ldapwhoami`
([ldapsearch(1)](https://www.openldap.org/software/man.cgi?query=ldapsearch&apropos=0&sektion=1&manpath=OpenLDAP+2.6-Release&format=html), ldapmodify(1)). They share their options, so learn this table once and you can read any of them:

| Option | Means |
|---|---|
| `-H ldap://ldap1.harbor.test` | the server, as an LDAP Uniform Resource Locator (URL); `ldapi:///` is the local socket |
| `-x` | a **simple** bind: a DN and a password, as opposed to a SASL mechanism |
| `-D cn=admin,dc=harbor,dc=test` | the DN to bind as; without `-D`, the bind is anonymous |
| `-W` | ask for the password at a prompt (`-w PASSWORD` gives it on the command line, where other users and the shell history see it) |
| `-Y EXTERNAL` | a SASL bind with the EXTERNAL mechanism, used with `ldapi:///` |
| `-Q` | quiet SASL: don't print the SASL messages |
| `-LLL` | print the results as plain LDIF, without comments or the version line |
| `-b BASE` | the search base |
| `-s base\|one\|sub` | the search scope (default `sub`) |
| `-f FILE` | read the entries or changes from an LDIF file |

After the options, `ldapsearch` takes a filter and then the attributes to return; `dn` alone returns
just each entry's name.

### LDIF for changes

The files in `/root/ldif` are LDIF **content**: whole entries, one block per entry. `ldapmodify` also reads
LDIF **change records** (Request for Comments (RFC) 2849), which say what to do to an entry:

```text
dn: cn=staff,ou=groups,dc=harbor,dc=test     the entry to change
changetype: modify                           modify, add, delete or modrdn
delete: memberUid                            add:, delete: or replace: an attribute
memberUid: erin                              which value; without it, delete: removes them all
-                                            a lone - ends one change; another may follow
```

## Part 1 — The server's own configuration, and the top of the tree

### The idea

Before anything goes into a directory, someone decides its suffix and who may change it. slapd holds that
decision in `cn=config`, and you can read it like any other entry. Then the tree needs its top, a parent
for every branch. LDAP refuses an entry whose parent doesn't exist yet: the RFC says the parent "MUST exist" and
answers a violation with noSuchObject ([RFC 4511 §4.7](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.7)).

The RFC states the rule without giving a reason, so
the practical consequence is what matters here: a tree is always loaded from the top down.

### See it

Read the database entries in `cn=config`, on `ldap1`:

```bash on:ldap1
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config '(olcDatabase=*)' olcDatabase olcSuffix olcRootDN olcAccess
```

- `-b cn=config` searches the configuration database; the filter `(olcDatabase=*)` keeps the entries
  that describe a database.
- The four attribute names after the filter are what to print.

```text
dn: olcDatabase={-1}frontend,cn=config
olcDatabase: {-1}frontend

dn: olcDatabase={0}config,cn=config
olcDatabase: {0}config
olcAccess: {0}to * by dn.exact=gidNumber=0+uidNumber=0,cn=peercred,cn=external
 ,cn=auth manage by * break

dn: olcDatabase={1}mdb,cn=config
olcDatabase: {1}mdb
olcSuffix: dc=harbor,dc=test
olcAccess: {0}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {1}to attrs=shadowLastChange by self write by * read
olcAccess: {2}to * by * read
olcRootDN: cn=admin,dc=harbor,dc=test
```

Read it database by database:

| Entry | What it is |
|---|---|
| `{-1}frontend` | settings for every database at once (here only a size limit, which isn't printed) |
| `{0}config` | `cn=config` itself. Its one rule gives `manage` to root on the local socket, the long DN `gidNumber=0+uidNumber=0,cn=peercred,cn=external,cn=auth` that SASL EXTERNAL makes for root, and `break` hands everyone else on to slapd's default: no access |
| `{1}mdb` | the Harbor data. `olcRootDN` is the database's administrator, who is never stopped by access rules. Its three rules are Debian's starting set: password hashes for their owner and for binding only, and **everything else readable by everyone, signed in or not** |

A long value is folded onto the next line with a leading space (LDIF's rule, [RFC 2849](https://www.rfc-editor.org/rfc/rfc2849.html)). The root DN's
password, `olcRootPW`, isn't in the output because it wasn't asked for; it is stored hashed.

The card shows what you are about to do: build the tree from the top down, then search it. Keep it open
while you do Task 1 and Task 2: each dot is a real LDAP message between `ws1` and `ldap1`.

```show
title: "LDAP messages between ws1 and ldap1"
text: "Do Task 1 and Task 2 while this card is live: each dot is one LDAP message, a bind, an add or the server's answer."
live:
  link: ws1:eth1
  filter: tcp port 389
```

**Predict.** `people.ldif` holds entries under `ou=people,dc=harbor,dc=test`. What will `ldapadd` say if
you load it before `base.ldif`?

**Task 1.** On `ws1`, look at `base.ldif`, then try `people.ldif` first and load `base.ldif` after it.
`-W` asks for the administrator's password, `Admin-2026`:

```bash on:ws1
cat /root/ldif/base.ldif
ldapadd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -f /root/ldif/people.ldif
ldapadd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -f /root/ldif/base.ldif
```

### What happened

```text
adding new entry "uid=alice,ou=people,dc=harbor,dc=test"
ldap_add: No such object (32)
```

…for the first file, and for the second:

```text
adding new entry "dc=harbor,dc=test"

adding new entry "ou=people,dc=harbor,dc=test"

adding new entry "ou=groups,dc=harbor,dc=test"

```

The first `ldapadd` stopped at its first entry. Result code 32, `noSuchObject`, means the parent of the
entry doesn't exist ([RFC 4511 §4.7](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.7)). When part of the name does exist, the server adds a `matched DN`, the
deepest entry it found on the way (RFC 4511 §4.1.9).

Here it adds none: not even `dc=harbor,dc=test`
exists yet, though slapd serves that suffix. `base.ldif` then creates the top entry and both branches, in that order, so each parent
exists before its children. The top entry is a `dcObject` (it holds `dc: harbor`) and an `organization`
(it holds `o: Harbor Logistics`): an entry may have several object classes, as long as exactly one chain
of them is structural (`ldap-reading-design`).

```show
title: "What happened: people.ldif refused, base.ldif from the top down"
text: "Step through Task 1's two ldapadd runs from ws1 to ldap1, and the tree ldap1 holds after each answer."
tables:
  "ldap1: entries under dc=harbor,dc=test":
    columns: [entry, parent]
    rows: []
simulate:
  - caption: "people.ldif first. ws1 binds as cn=admin,dc=harbor,dc=test and sends its first entry, uid=alice,ou=people,dc=harbor,dc=test."
    send: [{path: [ws1, sw1, ldap1], label: "add uid=alice,ou=people…"}]
  - caption: "Nothing exists yet, not even dc=harbor,dc=test. ldap1 refuses with No such object (32), and ldapadd stops: the rest of the file is never sent."
    send: [{path: [ldap1, sw1, ws1], label: "No such object (32)", color: "#c92a2a"}]
  - caption: "base.ldif. Its first entry is dc=harbor,dc=test itself, the top of the suffix slapd serves, and ldap1 adds it."
    send: [{path: [ws1, sw1, ldap1], label: "add dc=harbor,dc=test"}, {path: [ldap1, sw1, ws1], label: success, color: "#2b8a3e", at: 1.6}]
    tables: {"ldap1: entries under dc=harbor,dc=test": {set: [["dc=harbor,dc=test", "(top)"]]}}
  - caption: "Then ou=people and ou=groups. Their parent exists now, so both are added. Each parent came before its children."
    send: [{path: [ws1, sw1, ldap1], label: "add ou=people, ou=groups"}, {path: [ldap1, sw1, ws1], label: success, color: "#2b8a3e", at: 1.6}]
    tables: {"ldap1: entries under dc=harbor,dc=test": {set: [["ou=people", "dc=harbor,dc=test"], ["ou=groups", "dc=harbor,dc=test"]]}}
```

```quiz
question: "Later, with the top entry in place, an ldapadd of uid=alice,ou=people,dc=harbor,dc=test stops with No such object (32) and matched DN dc=harbor,dc=test. What does the server tell you?"
choices:
  - text: "alice already exists"
    why: "That would be Already exists (68). 32 says something on the way to the entry is missing."
  - text: "The entry's parent, ou=people, doesn't exist yet; the deepest existing part of the name is dc=harbor,dc=test"
    correct: true
    why: "An entry can only be added under an existing parent. The matched DN shows how far the server got."
  - text: "The administrator may not add entries under dc=harbor,dc=test"
    why: "A refused write is Insufficient access (50). And the root DN isn't stopped by access rules."
```

## Part 2 — People, groups and passwords the server hashes

### The idea

With the branches in place, the people and groups can go in. People have no password in HR's file, on
purpose: a password written into LDIF is stored exactly as written, readable by anyone who may read the
attribute.

The **Password Modify** extended operation ([RFC 3062](https://www.rfc-editor.org/rfc/rfc3062.html)) exists because, as that RFC's introduction puts it,
integrating LDAP with external authentication services introduced identities that are not DNs and
allowed passwords to be stored outside the directory, so an ordinary Modify can't always change a
password; "an alternative mechanism is needed."

The client asks the server to set the password instead, and slapd
stores it hashed, as `{SSHA}` by default (slapd-config(5), `olcPasswordHash`). `ldappasswd` sends that
operation.

### How the server stores a password

`{SSHA}` is a salted SHA-1: slapd picks random bytes (the salt), hashes the password with them, and
stores the scheme, the hash and the salt together, Base64-encoded ([slappasswd(8)](https://www.openldap.org/software/man.cgi?query=slappasswd&apropos=0&sektion=8&manpath=OpenLDAP+2.6-Release&format=html)). The salt makes two
equal passwords store differently. When alice binds, slapd hashes what she sent with her stored salt and
compares. Nobody, slapd included, can turn the stored value back into `Alice-2026`; why that still isn't
enough to let others read it is in `ldap-reading-design`, Decision 4.

```show
title: "A bind checked against the stored hash"
text: "Step through ldappasswd setting alice's password, and alice binding with it."
simplifies: "The real exchange is three LDAP messages each way; the salt and hash are shortened."
scene:
  type: ladder
  from: "ldap-directory-tree, OpenLDAP 2.6.10: ldappasswd and ldapwhoami on ws1"
  parties: [{ws1: "ws1 (ldap-utils)"}, {ldap1: "ldap1 (slapd)"}]
simulate:
  - caption: "ldappasswd binds as the administrator and sends a Password Modify request for alice's DN with the new password, Alice-2026. Today it crosses the LAN in the clear."
    send: [{from: ws1, to: ldap1, label: "Password Modify: uid=alice, new password",
            pdu: {proto: LDAP extended request, name: "1.3.6.1.4.1.4203.1.11.1", user: "uid=alice,ou=people,…", new password: "Alice-2026"}, tag: [user]}]
  - caption: "slapd picks a random salt, hashes Alice-2026 with it and stores {SSHA} with the hash and salt in alice's userPassword. It answers success."
    send: [{from: ldap1, to: ws1, label: "success (0)"}]
    mark: {ldap1: "{SSHA} hash"}
  - caption: "Later, a client binds as alice. A simple bind carries the DN and the password, again in the clear today."
    send: [{from: ws1, to: ldap1, label: "bind uid=alice, simple",
            pdu: {proto: LDAP bindRequest, name: "uid=alice,ou=people,…", authentication: simple}, tag: [name]}]
  - caption: "slapd hashes the password it received with alice's stored salt and compares. Equal: the bind succeeds, and the connection is now alice's."
    send: [{from: ldap1, to: ws1, label: "bindResponse success (0)"}]
    mark: {ldap1: "hash matches"}
  - caption: "Outcome: the password is checked without ever being stored. A wrong password gives Invalid credentials (49), and the hash never leaves ldap1."
```

**Predict.** After the next commands, will the administrator's search for alice's `userPassword` show
`Alice-2026`?

**Task 2.** Load the people and groups, give each person their password, then check alice's with a bind
of her own. `ldapwhoami` binds and asks the server who it thinks you are ([RFC 4532](https://www.rfc-editor.org/rfc/rfc4532.html)):

```bash on:ws1
ldapadd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -f /root/ldif/people.ldif
ldapadd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -f /root/ldif/groups.ldif
for u in alice bob carol dave erin; do
  ldappasswd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 \
    -s "${u^}-2026" "uid=$u,ou=people,dc=harbor,dc=test"
done
ldapwhoami -x -H ldap://ldap1.harbor.test -D uid=alice,ou=people,dc=harbor,dc=test -w Alice-2026
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b uid=alice,ou=people,dc=harbor,dc=test -s base userPassword
```

- `ldappasswd -s NEW DN` sets the password of `DN` to `NEW`. Without `-s` it asks the server to make one
  up. `${u^}` is bash for the value of `u` with its first letter in capitals, so `alice` gives `Alice-2026`.
- The loop gives `-w Admin-2026` on the command line, so you aren't asked five times. That is fine for a
  lab password and a bad habit for a real one.
- `-s base` with alice's DN as the base reads her one entry.

### What happened

```text
dn:uid=alice,ou=people,dc=harbor,dc=test
dn: uid=alice,ou=people,dc=harbor,dc=test
userPassword:: e1NTSEF9Wk85aE5zSXRPYkY0VldEYlQxVVdLdlZKYTlLQ2NjZXA=
```

`ldapwhoami` printed alice's DN: the bind with `Alice-2026` succeeded, so slapd checked her password. The
search, as the administrator, shows `userPassword::` with **two** colons. In LDIF that means the value
after them is written in Base64 ([RFC 2849](https://www.rfc-editor.org/rfc/rfc2849.html)); `ldapsearch` writes `userPassword` that way. Decode it and you
get the stored value, not the password:

```bash on:ws1
echo e1NTSEF9Wk85aE5zSXRPYkY0VldEYlQxVVdLdlZKYTlLQ2NjZXA= | base64 -d; echo
```

```text
{SSHA}ZO9hNsItObF4VWDbT1UWKvVJa9KCccep
```

Your value differs: the salt is random. Only the administrator saw it here, because the root DN isn't
stopped by access rules; the first rule, `{0}`, keeps `userPassword` from everyone else.

```quiz
question: "Two people both have the password Summer-2026. Will their stored userPassword values be equal?"
choices:
  - text: "Yes, the same password always gives the same SHA-1 hash"
    why: "That is true of plain SHA-1, which is why {SSHA} adds a salt."
  - text: "No: each gets its own random salt, so the stored values differ"
    correct: true
    why: "The salt is hashed with the password and stored beside it, so equal passwords look different."
  - text: "No, because slapd encrypts each one with its own key"
    why: "Nothing is encrypted: a hash can't be decrypted. The difference comes from the salt."
```

## Part 3 — Finding entries: filters and scopes

### The idea

Every server that uses the directory will search it, thousands of times a day: SSSD asks for a user by
`uid`, a group by `cn`, every group that lists a user. A search is a base, a scope and a filter
(`ldap-reading-design`, Decision 3), and the filter is where mistakes hide: a search that is a little too
wide gives a server people it shouldn't know about.

The card follows one real search through the tree: SSSD's question about bob's groups, which you run by
hand below.

```show
title: "Which groups is bob in?"
text: "Step through the search for every posixGroup that names bob, from ou=groups with scope sub."
simplifies: "slapd uses its memberUid index to find candidates instead of reading every entry; the result is the same."
scene:
  type: tree
  layout: outline
  from: "ldap-directory-tree, OpenLDAP 2.6.10: ldapsearch -b ou=groups,dc=harbor,dc=test"
  nodes:
    - {id: top, label: "dc=harbor,dc=test"}
    - {id: people, label: "ou=people", parent: top}
    - {id: groups, label: "ou=groups", parent: top}
    - {id: staff, label: "cn=staff: alice, erin", parent: groups}
    - {id: ops, label: "cn=ops: bob", parent: groups}
    - {id: helpdesk, label: "cn=helpdesk: carol", parent: groups}
    - {id: contractors, label: "cn=contractors: dave", parent: groups}
simulate:
  - caption: "The base is ou=groups and the scope sub, so ou=people and the top entry are never looked at."
    mark: {groups: {text: base, tone: info}, people: {text: "out of scope", tone: muted}, top: {text: "out of scope", tone: muted}}
  - caption: "The filter is (&(objectClass=posixGroup)(memberUid=bob)). ou=groups itself is an organizationalUnit: the first half fails."
    mark: {groups: {text: "base · no match", tone: muted}}
  - caption: "staff, helpdesk and contractors are posixGroups, but none lists memberUid bob: the second half fails."
    mark: {staff: {text: no match, tone: muted}, helpdesk: {text: no match, tone: muted}, contractors: {text: no match, tone: muted}}
  - caption: "cn=ops matches both halves and is returned. That one entry is bob's list of groups, with his own gidNumber 20002 as his primary group."
    mark: {ops: {text: returned, tone: ok}}
```

**Predict.** One person's mail address isn't at harbor.test. Which filter finds them: `(mail=*)`,
`(!(mail=*@harbor.test))` or `(&(objectClass=inetOrgPerson)(!(mail=*@harbor.test)))`?

**Task 3.** Run the searches. Then write two answers on `ws1`, each straight from a search: the
`entryUUID` of the person with an outside address in `/root/answers/outside-mail`, and the number of
entries the one-level search under `dc=harbor,dc=test` returns in `/root/answers/one-level`:

```bash on:ws1
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b ou=groups,dc=harbor,dc=test '(&(objectClass=posixGroup)(memberUid=bob))' cn gidNumber
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b ou=people,dc=harbor,dc=test '(&(objectClass=inetOrgPerson)(!(mail=*@harbor.test)))' uid mail
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b dc=harbor,dc=test -s one '(objectClass=*)' dn
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b dc=harbor,dc=test '(uidNumber>=10004)' uid uidNumber
```

No `-D`: these searches are anonymous, and Debian's starting rule `{2}to * by * read` lets anyone read
them. Keep that in mind for the next lab.

Every entry also has attributes nobody wrote: slapd keeps them for itself. These **operational
attributes** say when the entry was made and changed, by whom, and give it an `entryUUID`, a number
slapd made up for it when it was added, which stays the same even if the entry is renamed ([RFC 4512
§3.4](https://www.rfc-editor.org/rfc/rfc4512.html#section-3.4), RFC 4530). A search returns them only when you name them, or ask for all of them with `+`
(RFC 4511 §4.5.1.8, RFC 3673):

```bash on:ws1
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b uid=alice,ou=people,dc=harbor,dc=test -s base '+'
```

Now write the two answers. Each search's output goes straight into its file: `sed -n 's/^entryUUID: //p'`
prints only the value after `entryUUID: `, and `grep -c '^dn:'` counts the entries:

```bash on:ws1
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b ou=people,dc=harbor,dc=test \
  '(&(objectClass=inetOrgPerson)(!(mail=*@harbor.test)))' entryUUID | sed -n 's/^entryUUID: //p' > /root/answers/outside-mail
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b dc=harbor,dc=test -s one '(objectClass=*)' dn | grep -c '^dn:' > /root/answers/one-level
cat /root/answers/outside-mail /root/answers/one-level
```

### What happened

```text
dn: cn=ops,ou=groups,dc=harbor,dc=test
cn: ops
gidNumber: 20002

dn: uid=dave,ou=people,dc=harbor,dc=test
uid: dave
mail: dave@contractor.example

dn: ou=groups,dc=harbor,dc=test

dn: ou=people,dc=harbor,dc=test

dn: uid=dave,ou=people,dc=harbor,dc=test
uid: dave
uidNumber: 10004

dn: uid=erin,ou=people,dc=harbor,dc=test
uid: erin
uidNumber: 10005
```

The first search is what SSSD sends to learn a user's groups (`ldap-directory-sssd`), and it returns only
cn=ops, as the card did. The second uses `!` around one condition and `&` to keep it to people: just dave,
the contractor. Without the `objectClass` half, any entry without a harbor.test address would match, the
branches and groups included, since they have no `mail` at all.

The third, scope `one`, returns the two
branches and not the top entry itself. The last compares numbers: `uidNumber` has an ordering in its
schema, so `>=` works on it as a number, not as text.

alice's operational attributes, and the two answer files (your `entryUUID`s and times differ: slapd
makes them when the entries are added):

```text
dn: uid=alice,ou=people,dc=harbor,dc=test
structuralObjectClass: inetOrgPerson
entryUUID: 13708b90-94fd-1041-9e61-53d17b726764
creatorsName: cn=admin,dc=harbor,dc=test
createTimestamp: 20261225222003Z
entryCSN: 20261225222003.996684Z#000000#000#000000
modifiersName: cn=admin,dc=harbor,dc=test
modifyTimestamp: 20261225222003Z
entryDN: uid=alice,ou=people,dc=harbor,dc=test
subschemaSubentry: cn=Subschema
hasSubordinates: FALSE
```

```text
138b2fb8-94fd-1041-9e64-53d17b726764
2
```

- `creatorsName` and `modifiersName` say who added and last changed the entry, and the two timestamps
  when, in Coordinated Universal Time (UTC, the `Z`). The administrator loaded the tree, so it is `cn=admin` for every entry here.
- `entryCSN` is a change sequence number: the time of the last change, with counters after it.
  `ldap-directory-replication` compares these between two servers.
- `structuralObjectClass`, `entryDN`, `subschemaSubentry` and `hasSubordinates` are worked out by slapd:
  the entry's one structural class, its own name, where its schema is published, and whether anything
  is below it.
- The first answer is dave's `entryUUID`, written by the search itself; the second is the two branches.

```quiz
question: "A search with base dc=harbor,dc=test and scope one returns ou=people and ou=groups. Why not alice?"
choices:
  - text: "Anonymous searches may not read people"
    why: "The other searches read people anonymously; rule {2} still lets everyone read."
  - text: "alice is two levels below the base, and scope one looks only at the base's children"
    correct: true
    why: "Her entry is under ou=people, which is under the base. Scope sub would include her."
  - text: "The filter (objectClass=*) doesn't match people"
    why: "Every entry has an objectClass, so (objectClass=*) matches everything in scope."
```

## Part 4 — A leaver: changing and deleting entries

### The idea

Erin left on Friday. Two entries know about her: her own, and `cn=staff`, which lists `memberUid: erin`.
A `posixGroup` names its members by user name ([RFC 2307](https://www.rfc-editor.org/rfc/rfc2307.html)), so deleting her entry leaves the name
behind in the group, and nothing in LDAP stops you (`ldap-reading-design`, "Two ways to keep a group").
If a new person called erin joins next year, she would be in staff from her first day. So a leaver is two
changes: take her out of every group, then remove her entry.

```show
title: "Erin leaves: two changes, in order"
text: "Step through the two LDAP operations that remove Erin from the tree."
simplifies: "Only the entries that name erin are drawn; the other people and groups don't change."
scene:
  type: tree
  layout: outline
  from: "ldap-directory-tree, OpenLDAP 2.6.10: ldapmodify and ldapdelete on ws1"
  nodes:
    - {id: top, label: "dc=harbor,dc=test"}
    - {id: people, label: "ou=people", parent: top}
    - {id: alice, label: "uid=alice", parent: people}
    - {id: erin, label: "uid=erin", parent: people, hidden: true}
    - {id: groups, label: "ou=groups", parent: top}
    - {id: staff, label: "cn=staff: alice, erin", parent: groups, hidden: true}
    - {id: staff2, label: "cn=staff: alice", parent: groups, hidden: true}
simulate:
  - caption: "Before: erin has her own entry, and cn=staff names her in a memberUid value."
    add: [erin, staff]
    mark: {erin: {text: leaver, tone: warn}, staff: {text: "names erin", tone: warn}}
  - caption: "ldapmodify sends a Modify of cn=staff that deletes one value, memberUid: erin. alice's value stays."
    del: [staff]
    add: [staff2]
    mark: {staff2: {text: modified, tone: ok}}
  - caption: "ldapdelete sends a Delete of uid=erin. It has no children, so the server removes it."
    del: [erin]
  - caption: "Outcome: no entry names erin any more. A search for (|(uid=erin)(memberUid=erin)) finds nothing."
```

**Predict.** If you delete `uid=erin` first and the group second, does the order matter to the server?

**Task 4.** Remove erin from `cn=staff`, delete her entry, and check that nothing names her:

```bash on:ws1
ldapmodify -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'EOF'
dn: cn=staff,ou=groups,dc=harbor,dc=test
changetype: modify
delete: memberUid
memberUid: erin
EOF
ldapdelete -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W uid=erin,ou=people,dc=harbor,dc=test
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b dc=harbor,dc=test '(|(uid=erin)(memberUid=erin))' dn
```

- `<<'EOF'` … `EOF` gives `ldapmodify` the lines in between as its input (a shell "here document").
- `ldapdelete` takes the DN of the entry to delete; it refuses an entry that still has children
  (`notAllowedOnNonLeaf`, 66).

### What happened

```text
modifying entry "cn=staff,ou=groups,dc=harbor,dc=test"

```

…then nothing from `ldapdelete` (no news is success) and nothing from the search: no entry is left whose
`uid` or `memberUid` is erin. To the server the order didn't matter, because a `memberUid` value is just
text, not a link it checks.

It matters to people: remove access first and the account last, so there is
never a moment when an account is gone but its group memberships wait for the next person to get its name.

With `member` DN groups, OpenLDAP's `refint` overlay (a plug-in on the database) can remove a deleted entry from every group by itself
([slapo-refint(5)](https://www.openldap.org/software/man.cgi?query=slapo-refint&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)); with `memberUid` it is your job.

```quiz
question: "You delete uid=erin but forget cn=staff. A year later a new erin joins. What does she get on day one?"
choices:
  - text: "Nothing, because her entry is new"
    why: "Her entry is new, but cn=staff still names erin, and posixGroup membership is by name."
  - text: "Membership of staff, because the group still lists memberUid erin"
    correct: true
    why: "A memberUid value is plain text; it matches whoever has that user name now."
  - text: "An error: the server refuses to add a uid that a group already names"
    why: "The server doesn't relate memberUid values to entries, so nothing refuses it."
```

## Summary

- You loaded Harbor's people and groups from LDIF, top entry first, because LDAP refuses an entry whose parent doesn't exist yet with result code 32.
- slapd keeps its own configuration and the data in separate databases, and both are read and changed with LDAP; root reaches the configuration over a local socket, with no password.
- You set passwords with the Password Modify operation, so the server stored a salted hash instead of the text a plain LDIF file would have left readable.
- The salt makes two equal passwords store differently, and a bind is checked by hashing what was typed with the stored salt.
- A filter that is a little too wide returns entries it shouldn't: asking only for "no harbor.test address" also matches branches and groups, so you added a condition that keeps it to people.
- Every entry has operational attributes that slapd writes itself, and a search returns them only when you name them or ask for all of them.
- Removing a leaver took two changes, out of the group and then the entry, because a group that lists members by user name keeps the name after the entry is gone.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Configuration database | slapd's own settings, kept as entries: databases, schemas, access rules and certificate | Two databases in one server |
| Root DN | the database's administrator, who is never stopped by access rules | Part 1 — The server's own configuration, and the top of the tree |
| Simple bind | a bind with a DN and a password, as opposed to a SASL mechanism | The tools and their options |
| LDIF content | whole entries in a file, one block per entry | LDIF for changes |
| LDIF change record | a block that says what to do to an entry: modify, add, delete or rename | LDIF for changes |
| Password Modify | the extended operation that asks the server to set a password, which slapd then stores hashed | Part 2 — People, groups and passwords the server hashes |
| Salt | random bytes hashed together with a password, so equal passwords store differently | How the server stores a password |
| Operational attribute | an attribute slapd keeps for itself, returned only when asked for | Part 3 — Finding entries: filters and scopes |
| entryUUID | a number slapd gives an entry when it is added, which stays the same if the entry is renamed | Part 3 — Finding entries: filters and scopes |

## Verify

```console
labctl check ldap-directory-tree
```

## Security lens

- Everything in this lab crossed the LAN unencrypted: the administrator's password at every bind, the
  passwords `ldappasswd` set, every entry. `ldap-directory-protect` captures one and then turns on TLS.
- Debian's starting rule `{2}to * by * read` lets anyone who can reach port 389 read the whole staff list
  without signing in. A directory with real data needs rules before it goes on the network.
- `-w PASSWORD` on a command line is visible to other users (in `ps`) and in the shell history. Use `-W`,
  or `-y FILE` with a file only you may read.
- The root DN is never stopped by access rules. Use it to build the tree, then give people and programs
  their own accounts with only the rights they need (next lab).
- A leaver is never finished until every group that names them is cleaned up; with `memberUid` groups,
  search for `(memberUid=<name>)` before you delete the person.

## Further consideration

1. Harbor wants contractors in their own branch, `ou=contractors,dc=harbor,dc=test`. What would that cost
   when a contractor is hired as staff, and what would you gain?
2. HR's export carried no passwords. What else would you insist it leaves out, or that only some readers
   may see?
3. How would you load 5,000 people without sending 5,000 separate LDAP operations over the network? Look up
   `slapadd` and when it may be used.
4. A search filter is built from a name typed into a web form. What could go wrong, and how does RFC 4515's
   escaping help?

## Reference

- [OpenLDAP 2.6 Administrator's Guide, "Configuring slapd"](https://www.openldap.org/doc/admin26/slapdconf2.html):
  dynamic configuration and the deprecated slapd.conf (Introduction, Concepts)
- [OpenLDAP](https://www.openldap.org/): the project's current releases, a Long Term Support release in the 2.6 series (Introduction)
- [Debian, slapd in trixie](https://packages.debian.org/trixie/slapd): slapd 2.6.10 in Debian 13 (Introduction)
- [SSSD documentation](https://sssd.io/docs/introduction.html): SSSD as the client of OpenLDAP and other directory servers (Introduction)
- [OpenLDAP 2.6 Administrator's Guide, "Backends"](https://www.openldap.org/doc/admin26/backends.html): the
  recommended LMDB backend
- [RFC 2307](https://www.rfc-editor.org/rfc/rfc2307.html): posixGroup and memberUid
- [slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html):
  `cn=config`, `olcSuffix`, `olcRootDN`, `olcRootPW`, `olcPasswordHash` (Concepts, Parts 1 and 2)
- [slapd-mdb(5)](https://www.openldap.org/software/man.cgi?query=slapd-mdb&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html):
  the `mdb` backend (Concepts)
- [ldapsearch(1)](https://www.openldap.org/software/man.cgi?query=ldapsearch&apropos=0&sektion=1&manpath=OpenLDAP+2.6-Release&format=html),
  [ldapmodify(1)](https://www.openldap.org/software/man.cgi?query=ldapmodify&apropos=0&sektion=1&manpath=OpenLDAP+2.6-Release&format=html),
  [ldapdelete(1)](https://www.openldap.org/software/man.cgi?query=ldapdelete&apropos=0&sektion=1&manpath=OpenLDAP+2.6-Release&format=html),
  [ldappasswd(1)](https://www.openldap.org/software/man.cgi?query=ldappasswd&apropos=0&sektion=1&manpath=OpenLDAP+2.6-Release&format=html)
  and [ldapwhoami(1)](https://www.openldap.org/software/man.cgi?query=ldapwhoami&apropos=0&sektion=1&manpath=OpenLDAP+2.6-Release&format=html):
  the tools and their options (all Parts)
- [slappasswd(8)](https://www.openldap.org/software/man.cgi?query=slappasswd&apropos=0&sektion=8&manpath=OpenLDAP+2.6-Release&format=html):
  `{SSHA}` and its salt (Part 2)
- [slapo-refint(5)](https://www.openldap.org/software/man.cgi?query=slapo-refint&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html):
  removing a deleted DN from groups (Part 4)
- [RFC 4511](https://www.rfc-editor.org/rfc/rfc4511.html): add and its `noSuchObject` result (§4.7), delete
  (§4.8), search (§4.5.1), result codes (Appendix A)
- [RFC 2849](https://www.rfc-editor.org/rfc/rfc2849.html): LDIF content and change records, `::` for Base64,
  folded lines (Concepts, Parts 1 and 2)
- [RFC 3062](https://www.rfc-editor.org/rfc/rfc3062.html): the Password Modify extended operation (Part 2)
- [RFC 4532](https://www.rfc-editor.org/rfc/rfc4532.html): the "Who am I?" operation (Part 2)
- [RFC 4515](https://www.rfc-editor.org/rfc/rfc4515.html): filters (Part 3)
- [RFC 4512 §3.4](https://www.rfc-editor.org/rfc/rfc4512.html#section-3.4): operational attributes, returned only when asked for (Part 3)
- [RFC 4530](https://www.rfc-editor.org/rfc/rfc4530.html): `entryUUID` (Part 3)
- [RFC 3673](https://www.rfc-editor.org/rfc/rfc3673.html): `+` for all operational attributes (Part 3)
