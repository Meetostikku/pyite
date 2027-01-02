# Who may be root: sudo rules in the directory

## Introduction

**What this lab is about.** `ldap-primer` split every sign-in into two questions: who are you, and what
may you do? `ldap-directory-sssd` answered the first from the directory. This lab answers one of the
second kind, who may be root, with sudo rules kept once in the directory, read over the Lightweight Directory Access Protocol (LDAP), instead of in a file on every
server.

**Where sudo's rules in the directory came from.** sudo itself is far older than its LDAP schema. It was first conceived and implemented by Bob Coggeshall and
Cliff Spencer around 1980 at the Department of Computer Science at SUNY/Buffalo, the State University of New York at Buffalo. Keeping the rules in LDAP
came much later: in 2003 Nationwide Mutual Insurance Company contributed code written by Aaron Spangler,
and those changes were incorporated into Sudo 1.6.8 ([Sudo, A Brief History of Sudo](https://www.sudo.ws/about/history/)).

**Where this lab fits.** This is the fourth of the six labs on Harbor's directory in the `id-ldap`
module. It follows `ldap-directory-sssd` and comes before `ldap-directory-accounts`, which gives every
account a password policy.

## Before you start

- `ldap-directory-sssd`: `srv1` and `srv2` read the directory through the System Security Services Daemon
  (SSSD), and `srv2` lets in only the `ops` group. This lab starts there.
- The access rules and the service account from the lab on protecting the directory: only administrators may
  write the rules you add, and SSSD's account reads them.
- `linux-users`: what `sudo` does and how a local `/etc/sudoers` rule reads.

## Scenario

bob runs Harbor's servers and needs to be root on all of them. carol on the helpdesk needs one thing: to
restart the web server on `srv1` when it hangs. Today each server would need its own `/etc/sudoers` lines
for that, kept the same by hand. Instead you write the two rules once, in the directory, which speaks the
Lightweight Directory Access Protocol (LDAP), and let SSSD bring them to both servers.

Then the test every such setup must pass: dave, a contractor, was put in `ops` for a week. The week is
over. You take him out, and make sure both servers stop letting him be root **now**.

**Lab credentials** (lab-local test values): the administrator `cn=admin,dc=harbor,dc=test` /
`Admin-2026`, each person `<Name>-2026`.

> **What's real here.** The sudo schema is the one the sudo project publishes for OpenLDAP's
> `cn=config`, from sudo 1.9.16p2, the version Debian 13 ships. sudo and SSSD read the rules exactly as
> they would in an office.

## Concepts for this lab

### A sudo rule as an entry

sudo's LDAP schema adds one object class, `sudoRole`. Each entry is one rule, and its attributes are the
parts of a sudoers line ([sudoers.ldap(5)](https://www.sudo.ws/docs/man/sudoers.ldap.man/)):

| Attribute | In a sudoers line | Matches | Example |
|---|---|---|---|
| `sudoUser` | who | a user name, or `%group` for a group's members | `%ops` |
| `sudoHost` | on which servers | a host name, or `ALL` | `srv1` |
| `sudoRunAsUser` | as whom | the user the command runs as; `ALL` is anyone | `root` |
| `sudoCommand` | what | a full path with its arguments, or `ALL` | `/usr/bin/systemctl restart nginx` |

So `cn=helpdesk-web` with `%helpdesk`, `srv1`, `root` and `/usr/bin/systemctl restart nginx` is the
sudoers line `%helpdesk srv1 = (root) /usr/bin/systemctl restart nginx`. Rules sit in their own branch,
`ou=sudoers`, which SSSD is told to search.

### How the rules reach a server

`/etc/nsswitch.conf` has `sudoers: files sss`: sudo reads `/etc/sudoers` and then asks SSSD, which keeps
the rules in its cache.

Why three refresh mechanisms rather than one? The manual page explains the trade-off.

A full refresh
deletes every cached rule and replaces it with all the rules on the server, which keeps the cache
consistent but can generate heavy traffic, so it should run only occasionally. A smart refresh fetches only rules that
are new or changed since the last update, so the cache grows in small steps. A rule that was deleted from
the directory is removed only by a full refresh.

The third, a rules refresh, runs when someone invokes
sudo, and re-downloads rules that have expired ([sssd-sudo(5)](https://manpages.debian.org/trixie/sssd-common/sssd-sudo.5.en.html), sssd-ldap(5)):

| Refresh | When | Fetches |
|---|---|---|
| full | soon after SSSD starts, then every 6 hours (`ldap_sudo_full_refresh_interval`, 21600 s) | every rule, replacing the cache, so deleted rules go too |
| smart | every 15 minutes (`ldap_sudo_smart_refresh_interval`, 900 s) | rules changed since the last refresh |
| rules | each time someone runs `sudo` | that user's rules, if their cached copy has expired |

The rule says `%ops`; whether dave is in `ops` is a different question, answered by SSSD's cache of
**groups**, which it keeps for 5400 seconds, 90 minutes, by default (`entry_cache_timeout`). That number is
the heart of Part 4.

## Part 1 — Teaching slapd a new kind of entry

### The idea

slapd refuses an entry whose object class it doesn't know. `sudoRole` isn't in the schemas Debian
loads, so before Task 1 an `ldapadd` of a sudo rule stops with:

```text
ldap_add: Invalid syntax (21)
	additional info: objectClass: value #0 invalid per syntax
```

The class is the first value (`#0`) of `objectClass`, and a value of `objectClass` must name a class in
the schema, so slapd counts an unknown one as bad syntax, before it looks at anything else in the
entry. `Object class violation (65)` is a different refusal: a class slapd knows, but an entry without
one of its required attributes, or with an attribute none of its classes allow.

So slapd has to learn
`sudoRole` first. In `cn=config`, a schema is just another
entry under `cn=schema,cn=config`, and adding it takes effect at once.

The directory will be searched for `sudoUser` and `sudoHost` every time anyone runs sudo, so those two
attributes get an index: a list, kept by slapd, from each value to the entries that have it, so a search
doesn't read every entry (slapd-mdb(5), `olcDbIndex`).

```show
title: "slapd learns sudoRole"
text: "Step through adding the schema and the index, and an entry that needs them."
simplifies: "The schema has more attributes than the four shown."
scene:
  type: tree
  layout: outline
  from: "ldap-directory-sudo, OpenLDAP 2.6.10 on ldap1: ldapadd -f /etc/ldap/schema/sudo.ldif"
  nodes:
    - {id: config, label: "cn=config"}
    - {id: schema, label: "cn=schema", parent: config}
    - {id: core, label: "{0}core, {1}cosine, …", parent: schema}
    - {id: sudo, label: "{4}sudo: sudoRole", parent: schema, hidden: true}
    - {id: mdb, label: "olcDatabase={1}mdb", parent: config}
simulate:
  - caption: "slapd knows core, cosine, nis and inetorgperson. An entry with objectClass: sudoRole is refused with Invalid syntax (21)."
    mark: {schema: {text: "no sudoRole", tone: bad}}
  - caption: "ldapadd over the local socket adds the sudo schema as a new child of cn=schema. slapd numbers it after the others."
    add: [sudo]
    mark: {schema: null, sudo: {text: "added", tone: ok}}
  - caption: "On the database, olcDbIndex gets sudoUser,sudoHost eq,sub: lookups by exact value and by part of a value are fast."
    mark: {mdb: {text: "index sudoUser, sudoHost", tone: info}}
  - caption: "Outcome: slapd accepts sudoRole entries, and the searches sudo will cause are indexed, all without a restart."
```

**Predict.** The schema file is content in the LDAP Data Interchange Format (LDIF), one entry. Which of the tools you know adds it, and as
whom?

**Task 1.** On `ldap1`, look at the start of the schema, add it, and index the two attributes:

```bash on:ldap1
head -12 /etc/ldap/schema/sudo.ldif
ldapadd -Q -Y EXTERNAL -H ldapi:/// -f /etc/ldap/schema/sudo.ldif
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
add: olcDbIndex
olcDbIndex: sudoUser,sudoHost eq,sub
LDIF
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=schema,cn=config -s one dn
```

- `-Y EXTERNAL -H ldapi:///`: root on the local socket, the only identity that may change `cn=config`.
- `eq,sub` indexes equality (`(sudoUser=bob)`) and substrings (`(sudoUser=*ops)`).

### What happened

```text
dn: cn=sudoschema,cn=schema,cn=config
objectClass: olcSchemaConfig
cn: sudoschema
#
# OpenLDAP schema file for Sudo in on-line configuration (OLC) format.
# Import using ldapadd or another suitable LDAP browser.
# Converted to OLC format by Frederic Pasteleurs <frederic@askarel.be>
#
olcattributetypes: ( 1.3.6.1.4.1.15953.9.1.1
    NAME 'sudoUser'
    DESC 'User(s) who may  run sudo'
    EQUALITY caseExactMatch
adding new entry "cn=sudoschema,cn=schema,cn=config"

modifying entry "olcDatabase={1}mdb,cn=config"

dn: cn={0}core,cn=schema,cn=config

dn: cn={1}cosine,cn=schema,cn=config

dn: cn={2}nis,cn=schema,cn=config

dn: cn={3}inetorgperson,cn=schema,cn=config

dn: cn={4}sudoschema,cn=schema,cn=config

```

The file's single entry is `cn=sudoschema,cn=schema,cn=config`, with the attribute types and the
`sudoRole` class written in the schema language of Request for Comments (RFC) 4512. slapd added it as
`{4}sudoschema`, after the four schemas it already had.

```quiz
question: "Before Task 1, what would slapd have answered to an ldapadd of an entry with objectClass: sudoRole?"
choices:
  - text: "No such object (32)"
    why: "That is a missing parent. ou=sudoers is missing too, but the class is checked as well."
  - text: "Invalid syntax (21): objectClass: value #0 invalid per syntax"
    correct: true
    why: "A value of objectClass must name a class slapd has loaded; an unknown one fails the syntax check first."
  - text: "Object class violation (65)"
    why: "65 is for a class slapd knows, with a required attribute missing or an attribute it doesn't allow."
  - text: "Success: slapd stores any attributes it is given"
    why: "slapd checks every entry against its schema."
```

## Part 2 — Two rules, written once

### The idea

A rule in the directory is a rule on every server that reads it. That is the point, and also the danger:
a mistake is everywhere at once. Each rule should say exactly who, where, as whom and what.

```show
title: "Who may run what, where"
text: "Step through the two rules and what each person gets on each server."
simplifies: "Only the four people involved are shown."
scene:
  type: table
  from: "ldap-directory-sudo, the sudoRole entries cn=ops-admins and cn=helpdesk-web"
tables:
  "sudo rights":
    columns: [person, group, srv1, srv2]
    rows:
      - [bob, ops, "", ""]
      - [carol, helpdesk, "", ""]
      - [dave, contractors, "", ""]
      - [alice, staff, "", ""]
simulate:
  - caption: "cn=ops-admins: sudoUser %ops, sudoHost ALL, sudoRunAsUser ALL, sudoCommand ALL. bob is in ops: everything, everywhere."
    tables: {"sudo rights": {set: [[bob, ops, "(ALL) ALL", "(ALL) ALL"]]}}
    mark: {"sudo rights": {bob: ok}}
  - caption: "cn=helpdesk-web: %helpdesk, sudoHost srv1, as root, one command. carol gets it on srv1 and nothing on srv2."
    tables: {"sudo rights": {set: [[carol, helpdesk, "restart nginx", none]]}}
    mark: {"sudo rights": {carol: ok}}
  - caption: "dave is added to ops for the week, so the ops rule covers him too: he gets what bob gets."
    tables: {"sudo rights": {set: [[dave, "contractors, ops", "(ALL) ALL", "(ALL) ALL"]]}}
    mark: {"sudo rights": {dave: warn}}
  - caption: "alice is in no rule's sudoUser: no sudo anywhere."
    tables: {"sudo rights": {set: [[alice, staff, none, none]]}}
```

**Predict.** carol's rule names `srv1`. Who decides that it doesn't apply on `srv2`: `ldap1`, SSSD on
`srv2`, or sudo on `srv2`?

**Task 2.** On `ws1`, add the branch and both rules, then add dave to `ops`. `-W` asks for the
administrator's password:

```bash on:ws1
ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: ou=sudoers,dc=harbor,dc=test
objectClass: organizationalUnit
ou: sudoers

dn: cn=ops-admins,ou=sudoers,dc=harbor,dc=test
objectClass: sudoRole
cn: ops-admins
description: the ops team: every command, on every server
sudoUser: %ops
sudoHost: ALL
sudoRunAsUser: ALL
sudoCommand: ALL

dn: cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test
objectClass: sudoRole
cn: helpdesk-web
description: the helpdesk: restart the web server on srv1, nothing else
sudoUser: %helpdesk
sudoHost: srv1
sudoRunAsUser: root
sudoCommand: /usr/bin/systemctl restart nginx
LDIF
ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: cn=ops,ou=groups,dc=harbor,dc=test
changetype: modify
add: memberUid
memberUid: dave
LDIF
```

- The `%` in `%ops` makes it a group. Without it, sudo would look for a **user** named `ops`.
- `sudoCommand` is a full path. sudo compares the path of the program it is asked to run, so `systemctl`
  alone would never match.

### What happened

```text
adding new entry "ou=sudoers,dc=harbor,dc=test"

adding new entry "cn=ops-admins,ou=sudoers,dc=harbor,dc=test"

adding new entry "cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test"

modifying entry "cn=ops,ou=groups,dc=harbor,dc=test"

```

Three entries and one change. Nothing on the servers knows yet: SSSD on them has no sudo responder.

```quiz
question: "Why does carol's rule do nothing on srv2, though srv2 reads the same directory?"
choices:
  - text: "ldap1 refuses to give srv2 a rule that names srv1"
    why: "The directory hands out rules; it doesn't evaluate them."
  - text: "Its sudoHost is srv1, and sudo on srv2 checks sudoHost against its own name"
    correct: true
    why: "Each server's sudo decides which rules apply to it. (SSSD may also skip storing rules for other hosts.)"
  - text: "carol can't sign in to srv2"
    why: "True since the last lab, but the rule wouldn't apply on srv2 even if she could."
```

## Part 3 — The servers fetch the rules

### The idea

SSSD gets a third service, `sudo`, and is told where the rules are. At its first full refresh, a few
seconds after it starts, it downloads every rule into its cache. From then on, `sudo` asks SSSD, not the
network.

After that, a **smart refresh** every 15 minutes fetches only the rules changed since the last one, and
a **full refresh** every 6 hours replaces them all, which is how deleted rules leave the cache
([sssd-sudo(5)](https://manpages.debian.org/trixie/sssd-common/sssd-sudo.5.en.html), sssd-ldap(5)).

Debian also ships `sssd-sudo.socket`, which starts SSSD's sudo service on
first use, as the alternative to the `services` line (sssd-sudo(5)). The two ways don't mix, so the lab's
servers have the socket masked and use the `services` line.

```show
title: "bob runs sudo on srv2"
text: "Step through SSSD's first full refresh, then bob's sudo, answered from the cache."
simplifies: "sudo talks to SSSD through its own library, libsss_sudo; drawn as one message."
scene:
  type: ladder
  from: "ldap-directory-sudo, SSSD 2.10.1 and sudo 1.9.16p2 on srv2"
  parties: [{sudo: "sudo (srv2)"}, {sssd: "SSSD (srv2)"}, {ldap1: "ldap1"}]
simulate:
  - caption: "SSSD restarts with services = nss, pam, sudo. A few seconds later, its full refresh searches ou=sudoers for every sudoRole."
    send: [{from: sssd, to: ldap1, label: "search ou=sudoers (objectClass=sudoRole)"}]
  - caption: "ldap1 returns both rules. SSSD stores them in its cache."
    send: [{from: ldap1, to: sssd, label: "searchResEntry × 2"}]
    mark: {sssd: "2 rules cached"}
  - caption: "bob runs sudo -l. nsswitch.conf says sudoers: files sss; /etc/sudoers has nothing for bob, so sudo asks SSSD for bob's rules."
    send: [{from: sudo, to: sssd, label: "rules for bob?"}]
  - caption: "SSSD answers from the cache: the rules whose sudoUser is bob, or a group bob is in. bob is in ops, so cn=ops-admins."
    send: [{from: sssd, to: sudo, label: "cn=ops-admins"}]
  - caption: "sudo checks sudoHost (ALL matches srv2) and shows (ALL) ALL. No network was needed for this sudo."
    mark: {sudo: "(ALL) ALL"}
```

**Predict.** Right after you restart SSSD, `sudo -l -U bob` may show nothing at all for a few seconds.
Why?

**Task 3.** On `srv1` and on `srv2`, add the sudo service and the rules' branch, restart SSSD, and list
what bob, carol and dave may do. Run the same lines on both servers:

```bash on:srv1
sed -i 's/^services = nss, pam$/services = nss, pam, sudo/' /etc/sssd/sssd.conf
echo 'ldap_sudo_search_base = ou=sudoers,dc=harbor,dc=test' >> /etc/sssd/sssd.conf
systemctl restart sssd
sleep 15
sudo -l -U bob
sudo -l -U carol
sudo -l -U dave | tail -2
```

```bash on:srv2
sed -i 's/^services = nss, pam$/services = nss, pam, sudo/' /etc/sssd/sssd.conf
echo 'ldap_sudo_search_base = ou=sudoers,dc=harbor,dc=test' >> /etc/sssd/sssd.conf
systemctl restart sssd
sleep 15
sudo -l -U bob
sudo -l -U carol
sudo -l -U dave | tail -2
```

- `echo … >>` adds the line at the end of the file, which is inside `[domain/harbor]`, the last section.
- `sudo -l -U USER`, run as root, lists what `USER` may run here, without signing in as them.
- `sleep 15` waits for the first full refresh.
- Asking about dave makes each server look him up, groups and all, and keep the answer in its cache;
  Part 4 is about that cached answer.

### What happened

```text
Matching Defaults entries for bob on srv1:
    env_reset, mail_badpass, secure_path=/usr/local/sbin\:/usr/local/bin\:/usr/sbin\:/usr/bin\:/sbin\:/bin, use_pty

User bob may run the following commands on srv1:
    (ALL) ALL
Matching Defaults entries for carol on srv1:
    env_reset, mail_badpass, secure_path=/usr/local/sbin\:/usr/local/bin\:/usr/sbin\:/usr/bin\:/sbin\:/bin, use_pty

User carol may run the following commands on srv1:
    (root) /usr/bin/systemctl restart nginx
```

…and on `srv2`:

```text
Matching Defaults entries for bob on srv2:
    env_reset, mail_badpass, secure_path=/usr/local/sbin\:/usr/local/bin\:/usr/sbin\:/usr/bin\:/sbin\:/bin, use_pty

User bob may run the following commands on srv2:
    (ALL) ALL
User carol is not allowed to run sudo on srv2.
```

On both servers bob may run `(ALL) ALL`. carol may restart nginx on `srv1` and nothing on `srv2`. The
rules were written once; each server's sudo decided what applies to it.

```quiz
question: "If sudo -l -U bob, run right after the restart, shows no rules, why?"
choices:
  - text: "ldap1 refuses sudo searches for the first seconds"
    why: "ldap1 answers whenever asked; it is SSSD that hasn't asked yet."
  - text: "SSSD hadn't done its first full refresh yet, so its cache had no rules"
    correct: true
    why: "With an empty cache, the first full refresh runs a few seconds after start; until then sudo finds nothing in SSSD."
  - text: "bob's group membership hadn't been looked up yet"
    why: "SSSD looks bob up as soon as he is asked about. The rules themselves were missing."
```

## Part 4 — Taking a right away, everywhere, now

### The idea

Removing dave from `ops` in the directory is one change. But each server has cached his groups, and a
cached entry is trusted until it expires, 90 minutes by default. For that long, the rule `%ops` would still
match dave on a server that looked him up recently. `sss_cache` marks entries in a server's cache as
expired, so the next question goes to the directory ([sss_cache(8)](https://manpages.debian.org/trixie/sssd-tools/sss_cache.8.en.html)).

```show
title: "dave leaves ops"
text: "Step through the change on ldap1, then what each server believes before and after sss_cache."
simplifies: "Both servers looked dave up in Task 3; times are shortened."
scene:
  type: table
  from: "ldap-directory-sudo, SSSD 2.10.1: entry_cache_timeout 5400 s; sss_cache -u dave -g ops"
tables:
  "dave in ops?":
    columns: [where, believes, sudo for dave]
    rows:
      - [ldap1, "yes", ""]
      - [srv1 cache, "yes", "(ALL) ALL"]
      - [srv2 cache, "yes", "(ALL) ALL"]
simulate:
  - caption: "On ws1, memberUid: dave is deleted from cn=ops. The directory says no at once."
    tables: {"dave in ops?": {set: [[ldap1, "no", ""]]}}
    mark: {"dave in ops?": {ldap1: ok}}
  - caption: "srv1 and srv2 still have dave's groups cached from Task 3. Until they expire, up to 90 minutes, sudo there still matches %ops."
    mark: {"dave in ops?": {srv1 cache: bad, srv2 cache: bad}}
  - caption: "sss_cache -u dave -g ops on each server marks dave and the ops group expired. The next lookup asks ldap1."
    tables: {"dave in ops?": {set: [[srv1 cache, "no", none], [srv2 cache, "no", none]]}}
    mark: {"dave in ops?": {srv1 cache: ok, srv2 cache: ok}}
  - caption: "Outcome: one change in the directory, plus one command per server, and dave is root nowhere, now."
```

**Predict.** If you skip `sss_cache`, how long, at most, may dave still be root on a server that had
looked him up just before?

**Task 4.** Look at dave's rights on `srv1`, take him out of `ops` on `ws1`, check `srv1` again, then
expire its cache and check again. Do the same expiry on `srv2`:

```bash on:srv1
sudo -l -U dave | tail -2
```

```bash on:ws1
ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: cn=ops,ou=groups,dc=harbor,dc=test
changetype: modify
delete: memberUid
memberUid: dave
LDIF
```

```bash on:srv1
id dave
sss_cache -u dave -g ops
id dave
sudo -l -U dave
```

```bash on:srv2
sss_cache -u dave -g ops
sudo -l -U dave
```

### What happened

```text
User dave may run the following commands on srv1:
    (ALL) ALL
```

(`tail -2` kept only the last two lines), then, after the change and on `srv1`:

```text
uid=10004(dave) gid=20004(contractors) groups=20004(contractors),20002(ops)
uid=10004(dave) gid=20004(contractors) groups=20004(contractors)
User dave is not allowed to run sudo on srv1.
```

…and on `srv2`:

```text
User dave is not allowed to run sudo on srv2.
```

Straight after the change, `srv1` still listed `ops` for dave: its cache hadn't expired. After
`sss_cache`, `id dave` asked the directory and `ops` was gone, and `sudo -l` found no rule for him. In an
office, the same two steps belong in the checklist for anyone who leaves a group or the company; the
operations module comes back to how to do it on every server at once.

```quiz
question: "dave was removed from ops in the directory a minute ago. On srv1, sudo still lets him be root. What is the cause?"
choices:
  - text: "The sudo rule cn=ops-admins still names dave"
    why: "It names %ops, the group. The group changed; the rule didn't need to."
  - text: "srv1's SSSD still has dave's old groups in its cache, valid for up to 90 minutes"
    correct: true
    why: "sss_cache -u dave -g ops on srv1 expires them, so the next lookup asks the directory."
  - text: "The change hasn't reached ldap1 yet"
    why: "ldapmodify changed ldap1 directly, at once."
```

## Part 5 — Groups that name people by DN

### The idea

Harbor's Unix groups are RFC 2307 `posixGroup`s: they list members by user name, in `memberUid`, which is
what SSSD's default schema reads. Most applications that use a directory, and Active Directory in the
next modules, keep groups the other way: a `groupOfNames` lists each member by **distinguished name (DN)**, in `member`
([RFC 4519](https://www.rfc-editor.org/rfc/rfc4519.html)).

A DN can name a group too, so groups can sit inside groups. RFC 2307 defines
posixGroup as a structural class, and groupOfNames is structural too, so one entry can't be both; the
later rfc2307bis draft declares posixGroup auxiliary instead (RFC 2307; RFC 4519; draft-howard-rfc2307bis-02).
Two overlays, plug-ins on an OpenLDAP database, make DN-based groups easy to run (OpenLDAP 2.6 Administrator's Guide §12.7, §12.11):

| Overlay | Does |
|---|---|
| `dynlist` with `member+memberOf@groupOfNames*` | gives every entry a `memberOf` attribute, worked out at search time, listing the groups that name it, through nested groups too (the `*`) (slapo-dynlist(5)) |
| `refint` with `olcRefintAttribute: member` | when an entry is renamed or deleted, fixes every `member` value that named it (slapo-refint(5)) |

OpenLDAP also has an older `memberof` overlay, which maintains the list of groups an entry belongs to as
`memberOf` in the entry itself ([slapo-memberof(5)](https://www.openldap.org/software/man.cgi?query=slapo-memberof&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)). Its manual page warns that replication may deliver
entries in random order, and that consumers need their own copy of the overlay and must leave
that attribute out of replication.

By contrast, dynlist expands its values when an entry is returned, and its manual page
says it "can fully replace" memberof (slapo-dynlist(5)). `dynlist` needs the `groupOfURLs` class from the `dyngroup` schema,
which it names in its setting, so that schema is loaded first.

The wiki the office is installing will ask the directory who its editors and administrators are: two
`groupOfNames`, with the editors inside the administrators. SSSD never sees them: it looks for
`posixGroup`s, so these groups give nobody a Unix group or a sudo rule.

A server that should use groups
like these sets `ldap_schema = rfc2307bis` in SSSD, which reads `member` DNs and follows nesting up to
`ldap_group_nesting_level` (sssd-ldap(5)); that needs groups that are both `groupOfNames` and
`posixGroup`, which Debian's RFC 2307 schema doesn't allow, since both are structural classes.

```show
title: "Who is in wiki-admins?"
text: "Step through two groups by DN, memberOf worked out by dynlist, and a rename that refint follows."
simplifies: "Only the entries involved are drawn."
scene:
  type: tree
  layout: outline
  from: "ldap-directory-sudo, OpenLDAP 2.6.10 on ldap1: dynlist and refint on olcDatabase={1}mdb"
  nodes:
    - {id: groups, label: "ou=groups"}
    - {id: admins, label: "wiki-admins", parent: groups}
    - {id: editors, label: "wiki-editors", parent: groups}
    - {id: people, label: "ou=people"}
    - {id: alice, label: "uid=alice", parent: people}
simulate:
  - caption: "wiki-editors names alice and carol by DN (cn=wiki-editors,ou=groups,…). wiki-admins names bob, and the whole wiki-editors group."
    mark: {admins: {text: "member ×2", tone: info}, editors: {text: "member ×2", tone: info}}
  - caption: "A search asks for alice's memberOf. dynlist finds the groups that name her, and the groups that name those: wiki-editors and, through it, wiki-admins."
    mark: {alice: {text: "memberOf ×2", tone: ok}}
  - caption: "cn=wiki-editors is renamed cn=wiki-writers. refint changes the member value in wiki-admins that named the old DN."
    mark: {admins: {text: "member updated", tone: ok}, editors: {text: "now wiki-writers", tone: info}}
  - caption: "Outcome: membership is kept once, in the groups, and read either way: a group's members, or a person's groups."
```

**Predict.** After the rename, alice's `memberOf` will name which groups?

**Task 5.** On `ldap1`, load the `dyngroup` schema and the two overlays. On `ws1`, add the two groups,
read alice's `memberOf`, then rename the editors' group and read `wiki-admins` again:

On `ldap1`: the schema first, then the two modules, then the overlays on the database. In
`olcDynListAttrSet`, `groupOfURLs memberURL` is dynlist's own kind of group, kept by a search URL (Uniform Resource Locator, RFC 4516), which
Harbor doesn't use; `member+memberOf@groupOfNames*` says: for `groupOfNames` entries, a `member` value
gives the entry it names a `memberOf` value, and `*` follows nesting ([slapo-dynlist(5)](https://www.openldap.org/software/man.cgi?query=slapo-dynlist&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)):

```bash on:ldap1
ldapadd -Q -Y EXTERNAL -H ldapi:/// -f /etc/ldap/schema/dyngroup.ldif
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=module{0},cn=config
changetype: modify
add: olcModuleLoad
olcModuleLoad: dynlist
olcModuleLoad: refint
LDIF
ldapadd -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcOverlay=dynlist,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcDynListConfig
olcOverlay: dynlist
olcDynListAttrSet: groupOfURLs memberURL member+memberOf@groupOfNames*

dn: olcOverlay=refint,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcRefintConfig
olcOverlay: refint
olcRefintAttribute: member
LDIF
```

On `ws1`, the two groups:

```bash on:ws1
ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: cn=wiki-editors,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: wiki-editors
member: uid=alice,ou=people,dc=harbor,dc=test
member: uid=carol,ou=people,dc=harbor,dc=test

dn: cn=wiki-admins,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: wiki-admins
member: uid=bob,ou=people,dc=harbor,dc=test
member: cn=wiki-editors,ou=groups,dc=harbor,dc=test
LDIF
```

alice reads her own `memberOf`, and the `sssd` account asks the question the other way, who is in
`wiki-admins`, with a filter on `memberOf`:

```bash on:ws1
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D uid=alice,ou=people,dc=harbor,dc=test -w Alice-2026 \
  -b uid=alice,ou=people,dc=harbor,dc=test -s base memberOf
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 \
  -b dc=harbor,dc=test '(memberOf=cn=wiki-admins,ou=groups,dc=harbor,dc=test)' dn
```

Now rename the editors' group. `ldapmodrdn` changes an entry's name; `-r` drops the old `cn` value from
the entry. Then read `wiki-admins` again, with `modifiersName`:

```bash on:ws1
ldapmodrdn -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -r cn=wiki-editors,ou=groups,dc=harbor,dc=test cn=wiki-writers
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 \
  -b cn=wiki-admins,ou=groups,dc=harbor,dc=test -s base member modifiersName
```

### What happened

alice's own entry, read by alice, and the search on `memberOf`:

```text
dn: uid=alice,ou=people,dc=harbor,dc=test
memberOf: cn=wiki-editors,ou=groups,dc=harbor,dc=test
memberOf: cn=wiki-admins,ou=groups,dc=harbor,dc=test

dn: uid=alice,ou=people,dc=harbor,dc=test

dn: uid=bob,ou=people,dc=harbor,dc=test

dn: uid=carol,ou=people,dc=harbor,dc=test

dn: cn=wiki-editors,ou=groups,dc=harbor,dc=test
```

After the rename:

```text
dn: cn=wiki-admins,ou=groups,dc=harbor,dc=test
member: uid=bob,ou=people,dc=harbor,dc=test
member: cn=wiki-writers,ou=groups,dc=harbor,dc=test
modifiersName: cn=Referential Integrity Overlay
```

- Nobody wrote `memberOf` into alice's entry: dynlist worked it out for the search, from the two groups.
  `wiki-admins` is there through `wiki-editors`, because of the `*`.
- The filter `(memberOf=cn=wiki-admins,…)` answers "who is in wiki-admins, at any depth": bob directly,
  alice and carol through the editors, and the editors' group itself, which `wiki-admins` names.
- After the rename, `wiki-admins` names `cn=wiki-writers`, and `modifiersName` says who changed it: not
  the administrator, but refint, which writes as `cn=Referential Integrity Overlay`. Without refint, the
  group would still name `cn=wiki-editors`, an entry that no longer exists.
- `id alice` on `srv1` still shows only `staff`: SSSD reads `posixGroup`s, and these aren't.

```bash on:srv1
id alice
```

```text
uid=10001(alice) gid=20001(staff) groups=20001(staff)
```

```quiz
question: "cn=wiki-admins names bob and cn=wiki-editors; cn=wiki-editors names alice. With dynlist set to member+memberOf@groupOfNames*, what is alice's memberOf?"
choices:
  - text: "Only cn=wiki-editors: dynlist doesn't follow groups inside groups"
    why: "The * at the end of the setting asks it to, for searches (slapo-dynlist(5))."
  - text: "cn=wiki-editors and cn=wiki-admins"
    correct: true
    why: "She is named by wiki-editors, which is named by wiki-admins; with nesting on, both count."
  - text: "Nothing: memberOf is only filled in by the memberof overlay"
    why: "dynlist works memberOf out at search time; it can replace the memberof overlay."
```

## Summary

- You taught a running slapd a new kind of entry by adding sudo's schema to its configuration, and indexed the two attributes that every sudo lookup searches.
- Each sudo rule is one entry that says who, on which servers, as whom and what, and a rule written once applies on every server that reads the directory.
- SSSD downloads the rules into its cache, and sudo on each server decides which of them apply there: carol's rule works on srv1 and does nothing on srv2.
- A smart refresh fetches only new and changed rules; a deleted rule leaves the cache only at a full refresh.
- Taking dave out of the group in the directory wasn't enough: each server trusted its cached copy of his groups, by default for 90 minutes, until you expired it.
- Groups that list members by DN can sit inside other groups, and an overlay can work out each person's list of groups at search time.
- A second overlay follows a rename or a deletion and corrects the groups that named the entry, which it can do only for members named by DN.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Sudo rule entry | one entry of sudo's object class, whose attributes are the parts of a sudoers line | A sudo rule as an entry |
| Full refresh | SSSD's fetch of every rule, which replaces the cache and so removes deleted rules | How the rules reach a server |
| Smart refresh | SSSD's fetch of only the rules that are new or changed since the last one | How the rules reach a server |
| Rules refresh | the fetch, when someone runs sudo, of that user's rules that have expired in the cache | How the rules reach a server |
| Schema | the definitions of the attributes and object classes slapd knows, kept in its configuration | Part 1 — Teaching slapd a new kind of entry |
| Index | a list from each value to the entries that have it, so a search doesn't read every entry | Part 1 — Teaching slapd a new kind of entry |
| Cache expiry | marking entries in a server's cache as expired, so the next question goes to the directory | Part 4 — Taking a right away, everywhere, now |
| Group by DN | a group that lists each member by distinguished name, so it can also contain other groups | Part 5 — Groups that name people by DN |
| Dynamic list overlay | the overlay that works out, at search time, which groups name an entry | Part 5 — Groups that name people by DN |
| Referential integrity overlay | the overlay that fixes every member value that named a renamed or deleted entry | Part 5 — Groups that name people by DN |

## Verify

```console
labctl check ldap-directory-sudo
```

## Security lens

- **One place, one mistake everywhere.** A rule in the directory is on every server that reads it. Keep
  `sudoCommand ALL` to the people who run the servers, and name hosts and commands for everyone else.
- **Write access to `ou=sudoers` is root everywhere.** Anyone who can add a `sudoRole` can make themselves
  root on every server. Only administrators may write there; the service account reads it.
- **Removing a right takes two steps.** Change the directory, then expire the cached groups (or wait out
  `entry_cache_timeout`). Leaving the second step out is how a former member keeps their rights for an
  afternoon.
- **Full paths.** `sudoCommand` matches the program's path. A rule for `/usr/bin/systemctl restart nginx`
  doesn't allow `systemctl stop nginx`, and a rule for a script must protect the script from being changed.

## Further consideration

1. A rule for a shell, such as `/bin/bash`, gives everything that `ALL` gives. Which other common
   commands do the same, for example through an editor or a pager that can start a shell?
2. SSSD's full refresh replaces every cached rule, while the smart refresh only adds and changes. Why does
   deleting a rule need the full refresh, and how long can a deleted rule live on a server?
3. Shortening `entry_cache_timeout` to 60 seconds would make Part 4's problem small. What would it cost
   the directory, with a few hundred servers?

## Reference

- [Sudo, A Brief History of Sudo](https://www.sudo.ws/about/history/): sudo's first authors, and the
  LDAP code contributed in 2003 and incorporated into Sudo 1.6.8 (Introduction)
- [sudoers.ldap(5)](https://www.sudo.ws/docs/man/sudoers.ldap.man/)
- [sudo's schema for OpenLDAP cn=config, `docs/schema.olcSudo` at SUDO_1_9_16p2](https://github.com/sudo-project/sudo/blob/SUDO_1_9_16p2/docs/schema.olcSudo)
- [sssd-sudo(5)](https://manpages.debian.org/trixie/sssd-common/sssd-sudo.5.en.html)
- [sssd-ldap(5): ldap_sudo_full_refresh_interval, ldap_sudo_smart_refresh_interval](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)
- [sssd.conf(5): entry_cache_timeout](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)
- [sss_cache(8)](https://manpages.debian.org/trixie/sssd-tools/sss_cache.8.en.html)
- [slapd-mdb(5): olcDbIndex](https://www.openldap.org/software/man.cgi?query=slapd-mdb&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [RFC 4512: LDAP directory information models](https://www.rfc-editor.org/rfc/rfc4512.html)
- [RFC 4519: groupOfNames and member](https://www.rfc-editor.org/rfc/rfc4519.html)
- [RFC 2307](https://www.rfc-editor.org/rfc/rfc2307.html): posixGroup is structural; and the
  [rfc2307bis draft discussion](https://mailarchive.ietf.org/arch/msg/ldapext/MxeDAL_qVHj4ekUMZj_UWUdtoBI/),
  where draft-howard-rfc2307bis-02 declares it auxiliary
- [slapo-memberof(5)](https://www.openldap.org/software/man.cgi?query=slapo-memberof&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [slapo-dynlist(5)](https://www.openldap.org/software/man.cgi?query=slapo-dynlist&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
  and [slapo-refint(5)](https://www.openldap.org/software/man.cgi?query=slapo-refint&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [OpenLDAP 2.6 Administrator's Guide, §12.7 Dynamic Lists, §12.11 Referential Integrity](https://www.openldap.org/doc/admin26/overlays.html)
