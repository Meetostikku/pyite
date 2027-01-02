# Designing a directory: trees, schema, filters and access rules

## Introduction

**Where the module stands.** `ldap-primer` drew the Identity area's map: one account per person, kept in
a directory that every system reads with the Lightweight Directory Access Protocol (LDAP). It also showed
what a client and a directory say to each other, and told where LDAP came from. This lesson turns from
the conversation to the directory itself: how to lay it out and run it.

**The problem it solves.** A directory outlives the decisions made on its first day. Once servers,
applications and scripts store its entries' names, rely on its attributes and run its searches, a new
shape for the tree or a new rule for who may read what reaches every one of them. So the lesson takes the
decisions in the order a new directory meets them: where entries live, what they may hold, how clients
find them, who may read and change them, how the conversation is protected and how copies are kept.

**Where Unix accounts in LDAP came from.** RFC 2307, written by L. Howard, an independent consultant, and published in March 1998 as an Experimental
RFC, set out to let LDAP serve as the organizational name service for Unix, whose users and groups
until then lived in local files or in Network Information Service (NIS)
([RFC 2307 §1](https://www.rfc-editor.org/rfc/rfc2307.html#section-1)). Its `posixAccount` and `posixGroup` classes hold the Unix
login fields Decision 2 gives Harbor's people and groups.

**Where this lesson fits.** This is the second lesson of the `id-ldap` module, a reading between
`ldap-primer` and the labs. Each decision names the lab that puts it to work, from `ldap-directory-tree`,
which builds the tree, through `ldap-directory-protect`, `ldap-directory-sssd`, `ldap-directory-sudo` and
`ldap-directory-accounts` to `ldap-directory-replication`; `ldap-troubleshooting` then brings them
together.

## Before you start

- `ldap-primer`: the map of this area, what this module adds, and how a client and a directory talk:
  operations, result codes, binds, the root DSE and operational attributes.
- `users-reading-directory` Step 2: entries, distinguished names (DNs), attributes, the LDAP Data Interchange
  Format (LDIF), search and bind. This lesson goes from reading one entry to designing the whole tree.

## The big picture

A directory is a database that many systems read and few write. Servers look people up thousands of times
a day; an administrator changes an entry a few times a year. So a directory is designed for the readers:
names that don't change, entries every client understands, searches that find exactly what they should,
and rules that say who may read what.

Then it has to be protected on the wire, copied so it survives a
failure, watched from day to day, and read by clients that are set up well. This lesson covers those
decisions, using the tree you build in `ldap-directory-tree` as the example:

```text
dc=harbor,dc=test                       the company (each dc is one part of its DNS name, harbor.test)
├── ou=people                           every person, in one flat branch
│   ├── uid=alice    uid=bob    uid=carol    uid=dave    uid=erin
├── ou=groups                           every group
│   ├── cn=staff    cn=ops    cn=helpdesk    cn=contractors
├── ou=services                         accounts for programs, not people (ldap-directory-protect on)
│   ├── cn=sssd    cn=replicator
└── ou=sudoers                          sudo rules (ldap-directory-sudo)
```

```mermaid
flowchart TD
  A["1. Tree: where entries live<br/>(their DNs)"] --> B["2. Schema: what an entry may hold<br/>(object classes)"]
  B --> C["3. Searches: how clients find entries<br/>(base, scope, filter)"]
  C --> D["4. Access rules: who may read or change what<br/>(olcAccess)"]
  D --> E["5. The wire: TLS, strength, service accounts"]
  E --> F["6. Copies: replication"]
  F --> G["Day to day: logs, indexes, monitoring, backups"]
  G --> H["The client side: SSSD's settings and tools"]
```

## Concepts for this lesson

- **DIT** (Directory Information Tree): the whole tree of entries a server holds ([RFC 4512 §2](https://www.rfc-editor.org/rfc/rfc4512.html#section-2)).
- **DN** (distinguished name): an entry's full name, from the entry up to the top of the tree, such as
  `uid=alice,ou=people,dc=harbor,dc=test`. Its first part, `uid=alice`, is the **RDN** (relative
  distinguished name): the entry's name among its siblings.
- **Suffix** (or naming context): the top of the tree a server holds, here `dc=harbor,dc=test`.
- **Object class**: a named set of attributes an entry must and may have, from the server's **schema**.
- **Overlay**: a plug-in on an OpenLDAP database that adds behavior, such as `syncprov` for replication
  (slapd.overlays(5)).

## Decision 1: the shape of the tree

An entry's DN says where it sits in the tree. That makes the shape of the tree a decision about names,
and names are what other entries and programs remember: a group lists its members, a sudo rule names a
group, an application stores the DN of each user it knows.

There are two common shapes. **Flat**: every person under one `ou=people`, every group under one
`ou=groups`. **Split**: people under the site or department they belong to, such as
`uid=alice,ou=staff,ou=london,dc=harbor,dc=test`. A split tree looks tidy on an organization chart, but
people move.

When Alice moves from London to Leeds, her entry has to move too, which is an LDAP
**ModifyDN** operation ([RFC 4511 §4.9](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.9)). Her DN changes, and every place that stored the old DN now points at
nothing until someone updates it. In a flat tree her DN stays `uid=alice,ou=people,dc=harbor,dc=test`
however often she changes job; her site and department are attributes (`l`, `departmentNumber`) that
change with an ordinary modify.

So the usual advice is: branch by **kind of entry** (people, groups, servers, services), which never
changes, and keep the things that change (site, department, role) in attributes and group memberships.
Split a tree when there is a real reason to: a branch that another team administers, or a branch that is
replicated to some servers and not others, since both delegation and replication work on whole subtrees.
The RDN should be something that never changes either: `uid=alice` is better than `cn=Alice Ng`, because
people change their names.

```show
title: "Alice moves to Leeds"
text: "Step through a move in a tree split by site, and what it leaves behind in a group that names her by DN."
simplifies: "Only the entries that the move touches are drawn; the Leeds branch and the member DN are drawn for this example, beside Harbor's real group."
scene:
  type: tree
  layout: outline
  from: "Harbor's tree from ldap-directory-tree, with a split by site drawn for this example"
  nodes:
    - {id: top, label: "dc=harbor,dc=test"}
    - {id: london, label: "ou=london", parent: top}
    - {id: alice, label: "uid=alice", parent: london, hidden: true}
    - {id: leeds, label: "ou=leeds", parent: top}
    - {id: alice2, label: "uid=alice", parent: leeds, hidden: true}
    - {id: groups, label: "ou=groups", parent: top}
    - {id: g1, label: "member: …,ou=london", parent: groups}
simulate:
  - caption: "Before: alice lives under ou=london, and a group lists her by her full DN in a member value."
    add: [alice]
    mark: {alice: {text: "her DN", tone: info}, g1: {text: "points at her", tone: ok}}
  - caption: "She moves. ModifyDN gives her the new superior ou=leeds: her DN is now uid=alice,ou=leeds,dc=harbor,dc=test. The entry, its attributes and its entryUUID are the same."
    del: [alice]
    add: [alice2]
    mark: {alice2: {text: "new DN", tone: ok}}
  - caption: "The group still holds the old DN. Nothing in core LDAP updates it, so it points at an entry that no longer exists until someone fixes it, or the refint overlay does."
    mark: {g1: {text: "stale DN", tone: bad}}
  - caption: "Outcome: in a flat tree the move is a change to her l attribute, and her DN, and every reference to it, never changes."
```

```quiz
question: "Harbor's IT team wants to let each site's administrator manage the people at that site, and nothing else. Is that a reason to split ou=people by site?"
choices:
  - text: "No: access rules can't be limited to part of a tree"
    why: "They can: an access rule's to can name a subtree (slapd.access(5))."
  - text: "Yes: delegation works on whole subtrees, so a branch per site gives each administrator a subtree to own"
    correct: true
    why: "That is one of the real reasons to split. The cost is a ModifyDN whenever someone changes site."
  - text: "No: delegation needs a separate server per site"
    why: "One server can give each administrator a subtree with access rules."
```

```quiz
question: "Why is uid=alice a better RDN for a person than cn=Alice Ng?"
choices:
  - text: "cn can't be used in a DN"
    why: "cn is a common RDN, for groups and services among others."
  - text: "People change their names, and a changed RDN is a changed DN, with every reference to it"
    correct: true
    why: "The login name is chosen to stay fixed; the display name is free to change as an ordinary attribute."
  - text: "uid is indexed and cn isn't"
    why: "Indexes are set per attribute by the administrator; the reason is that the name shouldn't change."
```

<details class="deeper"><summary>Going deeper: what a ModifyDN does, and what keeps references in step</summary>

ModifyDN ([RFC 4511 §4.9](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.9)) has three parts: the entry, its **new RDN**, and optionally a **new superior**,
the parent it moves under. A flag, `deleteoldrdn`, says whether the old RDN's value is removed from the
entry's attributes. `ldapmodrdn`, or LDIF with `changetype: modrdn` (RFC 2849), sends one.

The entry keeps its `entryUUID` ([RFC 4530](https://www.rfc-editor.org/rfc/rfc4530.html)), so an application that stores the UUID rather than the DN
finds it again. References held as DNs in other entries, such as a group's `member` values, don't change
by themselves. OpenLDAP's **refint** overlay keeps them in step: it maintains "the cohesiveness of a
schema which utilizes reference attributes" (OpenLDAP 2.6 Administrator's Guide §12.11), rewriting or
removing references when an entry is renamed or deleted. It can only help with references that are DNs;
a `memberUid: alice` value is just text, which no overlay can tell from any other text.

</details>

## Decision 2: what an entry may hold

Every entry has one or more `objectClass` values, and each class is defined in the schema with the
attributes it **MUST** and **MAY** have ([RFC 4512 §2.4](https://www.rfc-editor.org/rfc/rfc4512.html#section-2.4)). There are three kinds. RFC 4512 states the rules
for each: an entry has precisely one structural class chain, which can't change, while auxiliary classes
augment an entry and can come and go over time. The RFC doesn't say why the kinds are split this way:

| Kind | What it means | Example |
|---|---|---|
| **structural** | what the entry *is*; every entry has exactly one structural class chain | `inetOrgPerson` (RFC 2798), `organizationalUnit`, `posixGroup` (RFC 2307) |
| **auxiliary** | extra attributes added to an entry of any kind | `posixAccount` and `shadowAccount` (RFC 2307): Unix login fields on a person |
| **abstract** | only for other classes to build on | `top`, which every class descends from |

Here is Alice's entry from the lab, with where each attribute comes from:

```text
dn: uid=alice,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson           structural: a person in an organization
objectClass: posixAccount            auxiliary: a Unix login (uidNumber, gidNumber, homeDirectory MUST)
objectClass: shadowAccount           auxiliary: password aging (shadowLastChange ...)
uid: alice                           posixAccount MUST
cn: Alice Ng                         inetOrgPerson MUST (from person)
sn: Ng                               inetOrgPerson MUST (from person)
mail: alice@harbor.test              inetOrgPerson MAY
departmentNumber: staff              inetOrgPerson MAY
uidNumber: 10001                     posixAccount MUST
gidNumber: 20001                     posixAccount MUST
homeDirectory: /home/alice           posixAccount MUST
loginShell: /bin/bash                posixAccount MAY
```

The server enforces this. Add an entry without `sn` and it is refused with objectClassViolation (65); add
an attribute no class of the entry allows and the same happens ([RFC 4511 Appendix A](https://www.rfc-editor.org/rfc/rfc4511.html#appendix-A)). That is a feature:
every client can rely on a person having a `cn` and a login having a `uidNumber`.

The schema is also why
the server has to *know* a class before you use it. In `ldap-directory-sudo` you add the sudo project's
schema to the running server before the sudo rules can go in.

```show
title: "alice's entry, checked against her classes"
text: "Step through the check slapd makes on every add and modify: each attribute must be allowed, and every MUST must be there."
simplifies: "Five of alice's attributes; the server checks every attribute and every class the same way."
scene:
  type: table
  from: "ldap-directory-tree, OpenLDAP 2.6.10: alice's entry from people.ldif"
tables:
  "uid=alice":
    columns: [attribute, value, required by]
    rows:
      - [cn, Alice Ng, "inetOrgPerson (MUST)"]
      - [sn, Ng, "inetOrgPerson (MUST)"]
      - [uidNumber, "10001", "posixAccount (MUST)"]
      - [homeDirectory, /home/alice, "posixAccount (MUST)"]
      - [mail, alice@harbor.test, "inetOrgPerson (MAY)"]
simulate:
  - caption: "The structural class, inetOrgPerson, brings cn and sn as MUST from person, and mail among many MAY attributes."
    mark: {"uid=alice": {cn: ok, sn: ok, mail: info}}
  - caption: "The auxiliary class posixAccount adds what a Unix login needs: uidNumber, gidNumber, homeDirectory and uid are MUST."
    mark: {"uid=alice": {uidNumber: ok, homeDirectory: ok}}
  - caption: "Suppose the LDIF had no sn line. inetOrgPerson's MUST isn't met, so the add is refused with objectClassViolation (65) and nothing is stored."
    tables: {"uid=alice": {set: [[sn, "(missing)", "inetOrgPerson (MUST)"]]}}
    mark: {"uid=alice": {sn: bad}}
  - caption: "Outcome: the schema is a contract. Every client can rely on what an entry of each class holds, because the server refused everything else at the door."
```

```quiz
question: "An HR import adds a person with objectClass inetOrgPerson and a uidNumber, but no posixAccount. What happens?"
choices:
  - text: "The entry is stored, and SSSD sees a Unix account"
    why: "uidNumber isn't allowed by inetOrgPerson; it comes with posixAccount."
  - text: "The add is refused: uidNumber isn't allowed by any of the entry's classes"
    correct: true
    why: "Each attribute must be MUST or MAY of one of the entry's classes; that is objectClassViolation (65)."
  - text: "slapd adds posixAccount by itself"
    why: "The server checks the classes it is given; it never adds one."
```

### Your own attributes: object identifiers and names

Sooner or later an office needs an attribute no standard schema has, such as a badge number. Every
attribute type and object class is named by an **object identifier** (OID), a dotted number that is
unique worldwide, and by a short name ([RFC 4512 §1.4](https://www.rfc-editor.org/rfc/rfc4512.html#section-1.4), §4.1).

The OID is what makes two schemas never
collide, so you never invent one: an organization asks IANA for a **Private Enterprise Number** and puts
its schema under `1.3.6.1.4.1.<number>` (RFC 4520 §3.1). Names starting with `x-` are for private use
(RFC 4520 §3.4). The sudo schema you load in `ldap-directory-sudo` is written exactly this way, by the
sudo project under its own number.

<details class="deeper"><summary>Going deeper: an attribute type, field by field</summary>

In `cn=config`, a schema is an entry under `cn=schema,cn=config` whose `olcAttributeTypes` and
`olcObjectClasses` values hold the definitions ([slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)). A definition for a badge number, with
`1.3.6.1.4.1.32473`, the Private Enterprise Number that RFC 5612 reserves for documentation, would be:

```text
olcAttributeTypes: ( 1.3.6.1.4.1.32473.1.1.1 NAME 'x-harborBadgeNumber'
  DESC 'Harbor building badge'
  EQUALITY caseIgnoreMatch
  SYNTAX 1.3.6.1.4.1.1466.115.121.1.15
  SINGLE-VALUE )
```

| Part | Means |
|---|---|
| `1.3.6.1.4.1.32473.1.1.1` | the OID: the enterprise's number, then its own numbering under it |
| `NAME` | the short name that LDIF and filters use |
| `EQUALITY caseIgnoreMatch` | how `(x-harborBadgeNumber=…)` compares: ignoring case (RFC 4517 §4.2.3) |
| `SYNTAX …1.15` | the value's syntax: Directory String, any Unicode text (RFC 4517 §3.3.6) |
| `SINGLE-VALUE` | at most one value per entry (RFC 4512 §4.1.2) |

An object class (`olcObjectClasses`) then names it in its `MAY` list, usually an auxiliary class, so
it can be added to people without touching `inetOrgPerson`. A real office would replace 32473 with its
own number from IANA.

</details>

### Numbers for Unix: uidNumber and gidNumber

A Linux server sees a person as a number, not a name: files belong to `uidNumber` 10001, not to alice.
So the numbers must be unique across the directory and must never collide with local accounts on any
server. Debian's policy gives 1000–59999 to accounts that `adduser` makes on each machine, 0–999 to
system accounts, and keeps 60000–65535 for Debian's own and reserved uses (Debian Policy §9.2.2).

Harbor's numbers, 10001 and up, sit inside
the local range, so a server's own `adduser` could one day hand out 10001 too. Directories usually pick
a block no server's `adduser` uses, and SSSD can be told to ignore anything outside it (`min_id`,
`max_id`, [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)).

Hand out numbers from one place, never "highest plus one" by two administrators
at once, and never reuse a leaver's number: files they owned would belong to the newcomer.

```quiz
question: "erin left, and her uidNumber 10005 is free. A new person, gina, is given 10005. What can go wrong?"
choices:
  - text: "Nothing: the number belongs to whoever has it now"
    why: "Files keep their owner's number, not their name. Anything erin owned now belongs to gina."
  - text: "Every file erin left on any server now belongs to gina"
    correct: true
    why: "The kernel only knows numbers. Never reuse a leaver's uidNumber."
  - text: "slapd refuses a uidNumber that was used before"
    why: "slapd keeps no history of numbers; uniqueness is the administrator's job, or an overlay's."
```

### Two ways to keep a group

RFC 2307 lets LDAP hold the users and groups that Unix servers otherwise keep in local files. Its
`posixGroup` class is **structural** and lists members by **user name** in `memberUid`, which is what a Unix server needs (the
fourth field of `/etc/group`) and what this module's labs use. LDAP's own group class, `groupOfNames`
(RFC 4519), is also structural and lists members by **DN** in `member`. Because an entry has only one
structural class chain, one entry can't be both.

An expired draft, rfc2307bis, which no standards body
adopted, redefined posixGroup as auxiliary so a group could carry both. A DN can't go stale by accident
the way a copied name can, since refint can follow it, and it can point at another group, so groups can
contain groups.

Some servers add the reverse attribute on each person, `memberOf`, listing the groups that name them. A
client can then ask one entry "which groups is alice in?" instead of searching every group. In OpenLDAP,
`memberOf` comes from an overlay. The **memberof** overlay writes it into each member's entry whenever a
group changes ([slapo-memberof(5)](https://www.openldap.org/software/man.cgi?query=slapo-memberof&sektion=5&manpath=OpenLDAP+2.6-Release)). Its manual page adds that this maintenance is internal to the server
and never replicated, so each consumer (a server that holds a copy, Decision 6) needs its own instance of the overlay and must exclude the
attribute from replication.

The **dynlist** overlay, in OpenLDAP 2.6, fills it in as entries are
returned, which its manual page says "can fully replace" memberof, and can follow nested groups
(slapo-dynlist(5)). Both need `member` DN groups, not `memberUid`, and `memberOf` is operational: ask
for it by name. Active Directory keeps `memberOf` on every user and group by itself, which you use in
`id-ad`.

On the client, SSSD's default `ldap_schema = rfc2307` reads `memberUid`. For `member` DN groups it needs
`rfc2307bis`, which also follows groups inside groups, two levels deep unless
`ldap_group_nesting_level` says otherwise ([sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)).

```show
title: "Which groups is bob in? Two kinds of group"
text: "Step through the question asked of a memberUid group and of a member DN group with memberOf."
simplifies: "Only cn=ops is drawn; the groupOfNames rows show the same group written with DNs, as rfc2307bis directories do."
scene:
  type: table
  from: "ldap-directory-tree, OpenLDAP 2.6.10: cn=ops; its member-DN form is drawn for comparison"
tables:
  "posixGroup (Harbor's)":
    columns: [attribute, value]
    rows:
      - [cn, ops]
      - [gidNumber, "20002"]
      - [memberUid, bob]
  "groupOfNames":
    columns: [attribute, value]
    rows:
      - [cn, ops]
      - [member, "uid=bob,ou=people,…"]
simulate:
  - caption: "Harbor's ops group names bob as text. To learn bob's groups, a client searches every group for memberUid=bob, as SSSD does with rfc2307: the search in ldap-directory-tree, Task 3."
    mark: {"posixGroup (Harbor's)": {memberUid: info}}
  - caption: "If bob is renamed, nothing notices that memberUid: bob is now wrong. It is just a string."
    mark: {"posixGroup (Harbor's)": {memberUid: warn}}
  - caption: "A groupOfNames names bob by DN. refint can rewrite it when bob's entry is renamed or deleted."
    mark: {"groupOfNames": {member: ok}}
  - caption: "With dynlist or memberof, bob's own entry answers memberOf: cn=ops,ou=groups,… when a client asks for that attribute by name."
    mark: {"groupOfNames": {member: ok}}
  - caption: "Outcome: name groups are simple and what Unix wants; DN groups need rfc2307bis on the client but can nest, stay in step, and give memberOf."
```

```quiz
question: "Harbor wants nested groups: ops-oncall inside ops, so that sudo rules for %ops also cover the on-call people. What must change?"
choices:
  - text: "Nothing: memberUid can name a group as well as a user"
    why: "memberUid holds user names; a Unix client reads each as a user, not as a group to expand."
  - text: "The groups become member DN groups, and SSSD reads them with ldap_schema = rfc2307bis"
    correct: true
    why: "Only a DN can point at another group, and rfc2307bis is SSSD's schema for following it, to ldap_group_nesting_level levels."
  - text: "Load the memberof overlay; it nests memberUid groups"
    why: "memberof works only on DN-valued membership; it doesn't read memberUid."
```

<details class="deeper"><summary>Going deeper: memberOf from dynlist, in one line</summary>

slapo-dynlist(5) gives this configuration for `memberOf` from static `groupOfNames` groups:

```text
overlay dynlist
dynlist-attrset groupOfURLs memberURL member+memberOf@groupOfNames
```

In `cn=config`, the same is an `olcOverlay=dynlist` entry under the database, with an
`olcDynListAttrSet` value. Read it as: dynamic groups are `groupOfURLs` entries whose members are found
by the search in `memberURL`, and they fill `member`; and `memberOf` is filled on members of dynamic
groups and of static `groupOfNames` groups. A `*` after the static class makes the values follow nested
groups.

The manual page lists the trade-offs: nesting works for searches but not for Compare, using
`memberOf` in a filter needs search access to `entryDN`, and filtering on dynamic values together with
paged results may give incomplete results.

Not to be confused with the older **dyngroup** overlay, which the Administrator's Guide (§12.6) calls
deprecated "as all of its functions are available using the Dynamic Lists overlay".

</details>

## Decision 3: finding entries

A search has three parts that decide which entries come back ([RFC 4511 §4.5.1](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.5.1)):

| Part | What it says | Values |
|---|---|---|
| **base** | the entry where the search starts | a DN, such as `ou=people,dc=harbor,dc=test` |
| **scope** | how far below the base to look | `base` (the base entry only), `one` (its children, not the base), `sub` (the base and everything below it) |
| **filter** | the condition each entry must meet | an expression in parentheses (RFC 4515) |

A client also says which **attributes** it wants back; with none listed, it gets every user attribute it
may read.

### Filters

A filter is a condition in parentheses. The basic ones compare one attribute ([RFC 4515 §3](https://www.rfc-editor.org/rfc/rfc4515.html#section-3)):

| Filter | Matches entries where | Harbor example |
|---|---|---|
| `(attr=value)` | an attribute has that value (equality) | `(uid=alice)` |
| `(attr=*)` | the attribute is present at all | `(mail=*)` |
| `(attr=pre*suf)` | a value matches with `*` standing for any text (substrings) | `(mail=*@harbor.test)` |
| `(attr>=value)` | a value is at least this, in the attribute's ordering | `(uidNumber>=10003)` |

Conditions combine with a prefix operator in front of a list, which takes some getting used to. Every
group of conditions is parenthesized, so there is no operator precedence to remember; RFC 4515 §3 gives
the grammar and RFC 4511 §4.5.1 the structure sent on the wire, but neither says why the notation was
chosen:

| Filter | Means |
|---|---|
| `(&(a)(b))` | a **and** b |
| `(\|(a)(b))` | a **or** b |
| `(!(a))` | **not** a (exactly one condition inside) |

So "every person whose mail address is outside harbor.test" is
`(&(objectClass=inetOrgPerson)(!(mail=*@harbor.test)))`: a person, and not a harbor.test address. Whether
`alice` matches `ALICE` depends on the attribute's matching rule in the schema; `uid` and `mail` ignore
case. A value that contains `*`, `(`, `)` or `\` must be escaped as `\2a`, `\28`, `\29` or `\5c`
([RFC 4515 §3](https://www.rfc-editor.org/rfc/rfc4515.html#section-3)). A program that puts a user's typed name straight into a filter without escaping it can be
tricked into a different search, the same mistake as SQL injection.

```show
title: "One filter, three scopes"
text: "Step through the same filter, (objectClass=*), from the top of the Harbor tree with each scope."
simplifies: "Only the people and groups branches are drawn, with three of the five people; the server checks every entry in the scope against the filter and returns those that match."
scene:
  type: tree
  layout: outline
  from: "ldap-directory-tree, OpenLDAP 2.6.10: ldapsearch -s base, one and sub"
  nodes:
    - {id: top, label: "dc=harbor,dc=test"}
    - {id: people, label: "ou=people", parent: top}
    - {id: alice, label: "uid=alice", parent: people}
    - {id: bob, label: "uid=bob", parent: people}
    - {id: carol, label: "uid=carol", parent: people}
    - {id: groups, label: "ou=groups", parent: top}
    - {id: staff, label: "cn=staff", parent: groups}
    - {id: ops, label: "cn=ops", parent: groups}
simulate:
  - caption: "The base of every search below is the top entry, dc=harbor,dc=test."
    mark: {top: {text: base, tone: info}}
  - caption: "Scope base: only the base entry itself is checked. One entry comes back. This is how a client reads one entry whose DN it already knows."
    mark: {top: {text: "base · returned", tone: ok}}
  - caption: "Scope one: only the base's children, not the base. ou=people and ou=groups come back: two entries, as the one-level search of ldap-directory-tree, Task 3, shows."
    mark: {top: {text: "base · not checked", tone: muted}, people: {text: returned, tone: ok}, groups: {text: returned, tone: ok}}
  - caption: "Scope sub: the base and everything below it, at any depth. Every entry in the tree comes back."
    mark: {top: {text: "base · returned", tone: ok}, alice: ok, bob: ok, carol: ok, staff: ok, ops: ok}
  - caption: "Outcome: base, one and sub decide where the server looks; the filter decides what it keeps. SSSD searches ou=people with scope sub and a filter such as (&(uid=alice)(objectClass=posixAccount))."
```

```quiz
question: "A login page builds the filter (uid=NAME) from what the user typed. Someone types * as the name. What does the search become, and what should the page have done?"
choices:
  - text: "(uid=*), which matches every entry with a uid; the page should have escaped * as \\2a"
    correct: true
    why: "Unescaped, * turns an equality filter into a presence filter (RFC 4515 §3). Escaping keeps the user's text a value."
  - text: "The search fails with a syntax error, so nothing can go wrong"
    why: "(uid=*) is a valid filter; it just isn't the one the page meant."
  - text: "slapd escapes it by itself"
    why: "The server can't know which * the program meant as a wildcard; escaping is the program's job."
```

```quiz
question: "Which filter finds the people in ops who have no mail attribute at all?"
choices:
  - text: "(&(departmentNumber=ops)(mail=))"
    why: "(mail=) isn't a valid presence test; presence is (mail=*)."
  - text: "(&(objectClass=inetOrgPerson)(departmentNumber=ops)(!(mail=*)))"
    correct: true
    why: "A person, in ops, and not having any mail value: & takes any number of conditions."
  - text: "(|(departmentNumber=ops)(!(mail=*)))"
    why: "| means or: that finds everyone in ops and everything without mail, branches included."
```

### Referrals

Sometimes the right answer is "not me, ask that server". A server sends a **referral**: a result that
carries one or more LDAP URLs of other servers ([RFC 4511 §4.1.10](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.1.10)). It is most often seen on a read-only
copy of a directory. A copy can't take a write, since its data comes from another server and would be
overwritten, so it answers each write with a referral to the server that can.

You get exactly that in
`ldap-directory-replication`, when ldap2 answers a change with `Referral (10)` and the URL of ldap1.
Each client decides whether to follow a referral by itself: SSSD does by default, and its `ldap_referrals`
option turns that off (sssd-ldap(5)).

```quiz
question: "ldapmodify sent to ldap2 prints Referral (10) and ldap://ldap1.harbor.test/uid=frank,…. Was the change made?"
choices:
  - text: "Yes, ldap2 passed it on to ldap1"
    why: "A consumer doesn't forward writes; it tells the client where to send them."
  - text: "No: the client must send it to ldap1 itself, or follow the referral (ldapmodify -C)"
    correct: true
    why: "A referral is an answer, not an action. ldapmodify prints it unless told to follow it."
  - text: "Yes, on ldap2 only, until ldap1 copies it"
    why: "ldap2 holds a read-only copy; it doesn't apply writes at all."
```

## Decision 4: who may read and change what

A directory holds the company's whole staff list and every password hash, so its access rules matter
more than the data's shape. OpenLDAP keeps them in the database's `olcAccess` attribute, one rule per
value, in order ([slapd.access(5)](https://www.openldap.org/software/man.cgi?query=slapd.access&sektion=5&manpath=OpenLDAP+2.6-Release)). Checking stops at the first rule whose target matches, so the
Administrator's Guide says to put special rules first and generic rules last. A clause can end with
break instead of the default stop, which lets other rules that match the same target be processed too
(slapd.access(5)):

```text
olcAccess: {0}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {1}to attrs=shadowLastChange by self write by users read by * none
olcAccess: {2}to * by users read by * none
```

Each rule reads **"to** *what* **by** *who* *how much*". `{0}` is the rule's place in the list.

| Part | Means | Values used here |
|---|---|---|
| `to` | which entries or attributes the rule is about | `attrs=userPassword`; `*` for everything; `dn.subtree="ou=people,dc=harbor,dc=test"` for one branch |
| `by` | who the clause is for | `self` (the entry the client signed in as), `anonymous` (not signed in), `users` (anyone signed in), `*` (everyone), one DN such as `dn.exact="cn=replicator,…"`, or the members of a group, `group.exact="…"` |
| access | how much that client gets | `none` < `disclose` < `auth` < `compare` < `search` < `read` < `write` < `manage` (each includes the ones before it) |

slapd reads them like this ([slapd.access(5)](https://www.openldap.org/software/man.cgi?query=slapd.access&sektion=5&manpath=OpenLDAP+2.6-Release)):

1. Go down the rules and stop at the **first** whose `to` matches the entry and attribute asked about.
   Later rules are never looked at, even if they would match too.
2. In that rule, go along the `by` clauses and stop at the **first** that matches the client.
3. If no rule matches, or no clause in the rule matches, access is denied: the list ends with an implicit
   `to * by * none`, and each rule's clauses with an implicit `by * none`. (A database with no `olcAccess`
   at all is the exception: then everyone may read everything, which is why a new directory needs rules
   before it holds real data.)

```show
title: "Who may read alice's password hash?"
text: "Step through four clients asking for alice's userPassword, and the rule and clause that answers each."
simplifies: "Only the three rules of ldap-directory-protect, and one attribute; slapd answers every attribute of every entry the same way."
scene:
  type: table
  from: "ldap-directory-protect, OpenLDAP 2.6.10: the rules of Task 4"
tables:
  "olcAccess on dc=harbor,dc=test":
    columns: [rule, to, by]
    rows:
      - ["{0}", "attrs=userPassword", "self write · anon auth · * none"]
      - ["{1}", "attrs=shadowLastChange", "self write · users read · * none"]
      - ["{2}", "*", "users read · * none"]
  "the answer":
    columns: [client, rule, clause, access]
    rows: []
simulate:
  - caption: "alice herself, signed in as uid=alice, asks for her userPassword. Rule {0} is the first whose 'to' matches; its first clause, self, matches her: write, which includes read."
    mark: {"olcAccess on dc=harbor,dc=test": {"{0}": ok}}
    tables: {"the answer": {set: [["alice (self)", "{0}", "self", "write"]]}}
  - caption: "A client that hasn't signed in asks for it. Rule {0} again; self doesn't match, anonymous does: auth. auth lets the server use the hash to check a password at a bind, never to send it."
    tables: {"the answer": {set: [["anonymous", "{0}", "anonymous", "auth"]]}}
  - caption: "SSSD's own account, cn=sssd, signed in, asks for it. Rule {0}; neither self nor anonymous matches, * does: none. Rule {2}'s users read never gets a say, because slapd stopped at rule {0}."
    mark: {"olcAccess on dc=harbor,dc=test": {"{2}": muted}}
    tables: {"the answer": {set: [["cn=sssd", "{0}", "*", "none"]]}}
  - caption: "The same account asks for alice's mail. Rules {0} and {1} are about other attributes, so rule {2} decides: users read."
    mark: {"olcAccess on dc=harbor,dc=test": {"{2}": ok}}
    tables: {"the answer": {set: [["cn=sssd (mail)", "{2}", "users", "read"]]}}
  - caption: "Outcome: order is everything. Put rule {2} first and its users read would hand every signed-in account every password hash."
```

```quiz
question: "Someone adds olcAccess: {0}to * by users read by * none in front of the three rules above. What can cn=sssd now read that it couldn't before?"
choices:
  - text: "Nothing new: the userPassword rule still protects the hashes"
    why: "slapd stops at the first rule whose to matches, and the new rule matches everything."
  - text: "Every attribute of every entry, password hashes included"
    correct: true
    why: "The new {0} matches first for everything; the old userPassword rule, now {1}, is never reached."
  - text: "Only the entries in ou=services"
    why: "to * covers every entry in the database."
```

### Why no one reads a password hash

The directory doesn't store passwords, it stores **hashes** of them: `{SSHA}` by default in OpenLDAP, a
salted SHA-1 ([slappasswd(8)](https://www.openldap.org/software/man.cgi?query=slappasswd&apropos=0&sektion=8&manpath=OpenLDAP+2.6-Release&format=html)). To check a password, slapd hashes what the client typed and compares. A hash
can't be turned back into the password, but it can be **guessed against**: someone who holds a copy can
try millions of likely passwords a second on their own computer, with no server to notice, slow them down
or lock the account.

That is why `{0}` gives `userPassword` to nobody but the person themselves (to change
it) and to anonymous only as `auth`. The exceptions are deliberate and few: a replication account that
must copy the whole directory, in `ldap-directory-replication`, gets read, and nothing else does. Why fast
hashes such as salted SHA-1 make that guessing easy, and what slower password hashes do about it, is in
`security-reading-authentication`.

```quiz
question: "Why does rule {0} give anonymous auth on userPassword, rather than none?"
choices:
  - text: "So that anyone can read the hash to check it themselves"
    why: "auth never sends the value; read would."
  - text: "Because a bind happens before the client is anyone: slapd needs auth on the hash to check the password of a client that is still anonymous"
    correct: true
    why: "Without anonymous auth, nobody could bind with a password at all (slapd.access(5))."
  - text: "It doesn't matter: the root DN checks every bind"
    why: "slapd checks binds against the entry's own userPassword, under the access rules."
```

<details class="deeper"><summary>Going deeper: least privilege, written down</summary>

`ldap-directory-protect` ends with rule `{2}to * by users read`: **any** account that can bind, every
employee's included, reads the whole directory except password hashes. That is the common starting
point, and it means `cn=sssd`'s password is worth no more than any employee's. Two tighter patterns you
will meet in real directories, in slapd.access(5) syntax:

```text
olcAccess: {0}to attrs=userPassword
  by self write
  by group.exact="cn=pwreset,ou=roles,dc=harbor,dc=test" =w
  by anonymous auth
  by * none
olcAccess: {1}to dn.subtree="ou=people,dc=harbor,dc=test"
  by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read
  by self read
  by * none
```

| Piece | What it does |
|---|---|
| `=w` | a privilege set instead of a level: write only. A level such as `write` includes `read`, so a helpdesk with `write` could read every hash; `=w` lets it set a new password and read nothing (slapd.access(5), `<priv>`) |
| `group.exact="cn=pwreset,…"` | the members of one group; by default slapd reads `member` DN values of a `groupOfNames` (slapd.access(5)), so this group can't be a `posixGroup` with `memberUid` |
| `dn.subtree="ou=people,…"` in `to` | the rule covers one branch only, so `ou=groups` and `ou=sudoers` get their own rules below it |
| `by self read` | each person still reads their own entry, but not their colleagues' |

`self write` lets people change their own password. A delegated helpdesk group
like this is the most common access-rule task in a real directory: the people who reset passwords get
exactly that, on the branch where people live.

</details>

## Decision 5: protecting the conversation

The access rules decide what each identity may do. They are worth nothing if anyone on the network can
read the passwords that prove those identities, and a simple bind carries the password as it is
([RFC 4513 §5.1.3](https://www.rfc-editor.org/rfc/rfc4513.html#section-5.1.3)). `ldap-directory-protect` captures one crossing the LAN. So the wire gets three
protections.

**TLS on every connection.** StartTLS upgrades a connection on port 389 ([RFC 4511 §4.14](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.14)); LDAPS speaks
TLS from the first byte on port 636. Both protect the same way once TLS is up. The fold below covers how the mail
protocols argued the choice between the two.

With StartTLS the client decides whether to ask, so it must refuse to go on without it: `-ZZ` on the
tools, and `ldap_id_use_start_tls`, which SSSD turns on by default ([sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)).

TLS protects only if
the client **checks the certificate**: signed by a CA it trusts, and naming the server it meant to reach
(RFC 4513 §3.1.3). `TLS_REQCERT demand`, the default of the LDAP tools, and SSSD's `ldap_tls_reqcert = hard` default do that check; `never` or `allow` throws the protection away.

<details class="deeper"><summary>Going deeper: StartTLS or a separate port</summary>

The LDAP RFCs don't say why
StartTLS was chosen over a separate port. For the mail protocols, the Internet Message Access Protocol (IMAP)
and the Post Office Protocol version 3 (POP3), RFC 2595 §7 gave reasons for preferring
an in-band upgrade: separate ports force a second URL scheme on users, imply only "secure" or "not
secure", use up port numbers, a limited resource, and had led clients to
implement only two policies, use SSL or don't. RFC 8314 §3 later recommended TLS from the first byte
on a dedicated port for mail between users' mail programs and their mail service providers, because it
had been deployed more successfully and is simpler to implement, while noting that correctly implemented
STARTTLS is not significantly different in security. Neither RFC mentions LDAP.

</details>

**A minimum strength on the server.** The client's promise isn't enough, because a misconfigured client
still sends the password before anything refuses it. slapd gives every connection a security strength factor (SSF), and `olcSecurity` sets what an operation needs: `simple_bind=128` refuses a simple bind on a
connection weaker than 128 with confidentialityRequired (13) ([slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)). The password has
already crossed the wire by then, which `ldap-directory-protect` shows; the refusal stops the habit,
not that one leak.

**One account per program.** Each program that reads the directory binds as its own service account,
with its own password and its own rules: `cn=sssd` for the servers' lookups, `cn=replicator` for the
copy. A leaked or retired program then costs one password change, and the log shows which program did
what. Root on the directory server itself needs no password (the primer's section on binds
explains how): `ldapi:///` with EXTERNAL, at SSF 71.

```show
title: "Four connections, four strengths"
text: "Step through the ways a client reaches ldap1 in this module, the strength slapd gives each, and what simple_bind=128 does with a password bind on it."
simplifies: "One row per way in; the numbers are slapd's own ssf= values from the labs' logs."
scene:
  type: table
  from: "ldap-directory-protect and -replication, OpenLDAP 2.6.10: slapd's log and the tools' output"
tables:
  "connections to ldap1":
    columns: [how, ssf, "simple bind with password"]
    rows:
      - ["ldap://, no -ZZ", "", ""]
      - ["ldap:// with -ZZ", "", ""]
      - ["ldaps://", "", ""]
      - ["ldapi:/// (root)", "", ""]
simulate:
  - caption: "Plain LDAP on port 389: nothing protects the connection, ssf 0. With simple_bind=128 the bind is refused, after the password has crossed the LAN."
    tables: {"connections to ldap1": {set: [["ldap://, no -ZZ", "0", "refused (13)"]]}}
    mark: {"connections to ldap1": {"ldap://, no -ZZ": bad}}
  - caption: "The same port with StartTLS first: TLS 1.3 with a 256-bit cipher, ssf 256. The bind goes through, inside TLS."
    tables: {"connections to ldap1": {set: [["ldap:// with -ZZ", "256", "success (0)"]]}}
    mark: {"connections to ldap1": {"ldap:// with -ZZ": ok}}
  - caption: "LDAPS on port 636: TLS from the first byte, the same strength, the same result."
    tables: {"connections to ldap1": {set: [["ldaps://", "256", "success (0)"]]}}
    mark: {"connections to ldap1": {"ldaps://": ok}}
  - caption: "Root on ldap1 over the local socket binds with EXTERNAL, no password at all, at the local socket's default strength."
    tables: {"connections to ldap1": {set: [["ldapi:/// (root)", "71", "no password used"]]}}
    mark: {"connections to ldap1": {"ldapi:/// (root)": info}}
  - caption: "Outcome: the client asks for TLS and checks the certificate; the server refuses binds below a strength; and the only bind without TLS is the one with no password."
```

```quiz
question: "A new application's LDAP settings have StartTLS on and certificate checking off (TLS_REQCERT never), \"because the certificate kept failing\". What is the risk?"
choices:
  - text: "None: the traffic is still encrypted"
    why: "Encrypted to whom? Without the check, anyone in the path can present their own certificate and read the password."
  - text: "Anyone who can sit between the application and ldap1 can pretend to be ldap1 and collect every password the application sends"
    correct: true
    why: "TLS without checking the server's identity protects against listening, not against impersonation (RFC 4513 §3.1.3). Fix the trust or the name, as ldap-troubleshooting does."
  - text: "slapd will refuse the connection"
    why: "The server doesn't know whether the client checked its certificate."
```

```quiz
question: "Harbor's backup tool, monitoring and wiki all bind as cn=sssd, because it already works. What is wrong with that?"
choices:
  - text: "Nothing: one account is simpler"
    why: "Simpler until one of them leaks the password, or until the log has to tell which program did something."
  - text: "Each program should have its own account: a leak then costs one password change, rules can fit each program, and the log names who did what"
    correct: true
    why: "One service account per program is the least-privilege habit this module builds on."
  - text: "cn=sssd can only bind from srv1 and srv2"
    why: "Nothing in the rules ties the account to an address; that is exactly why sharing it is risky."
```

<details class="deeper"><summary>Going deeper: certificates expire</summary>

The lab's certificates live 30 days (`ldap-directory-protect`); real ones a year or less. When slapd's
certificate expires, every client that checks it, which is every correct client, refuses StartTLS, and
with `-ZZ` and SSSD's defaults that means no lookups and no password logins until it is renewed. Only
servers with cached credentials keep letting people in, offline.

- **Watch the date.** `openssl x509 -noout -enddate -in FILE` prints a certificate's `notAfter` date
  ([openssl-x509(1)](https://docs.openssl.org/3.0/man1/openssl-x509/)); monitoring should warn weeks ahead.
- **Renew before, and check what is served.** After installing the new certificate and key
  (`olcTLSCertificateFile`, `olcTLSCertificateKeyFile`, [slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)), check what the server actually
  presents: `openssl s_client -connect ldap1.harbor.test:636` prints the certificate it receives
  (openssl-s_client(1)), and piping that into `openssl x509 -noout -enddate` gives its date.
- **Both servers.** A consumer has its own certificate; an expired one on ldap2 shows only on the day
  ldap1 fails and clients turn to ldap2.

</details>

## Decision 6: copies, and keeping them in step

One directory server is one failure away from nobody signing in to anything, cached logins aside. A
second server that keeps a copy gives clients somewhere else to go, spreads the reading, and can sit
closer to a distant office.

OpenLDAP's replication is **syncrepl**, built on the Content Synchronization operation (RFC 4533). It replaced an
earlier push-only tool that wasn't very tolerant of unavailable servers ("Going deeper: from slurpd to syncrepl", below). A **consumer** binds to the **provider** like any client and runs a search that keeps it up to date.

The Administrator's Guide says a syncrepl consumer synchronizes itself from any starting state, whatever the order of the
changes and however long it was out of contact (OpenLDAP 2.6 Administrator's Guide, §18).

<details class="deeper"><summary>Going deeper: from slurpd to syncrepl</summary>

OpenLDAP's earlier replication tool, slurpd, was inherited from the University of Michigan's LDAP
software. It worked only in push mode, from a replication log (the replog), and the 2.4 guide lists
its faults: it was not reliable, was extremely sensitive to the order of records in the replog, could
easily go out of sync and then needed manual intervention, and wasn't very tolerant of unavailable
servers, since a replica down for a long time could leave a replog too large to process. It was
removed in OpenLDAP 2.4
([OpenLDAP 2.4 Administrator's Guide, "Replacing Slurpd"](https://www.openldap.org/doc/admin24/replication.html)).

RFC 4533 was written by K. Zeilenga of the OpenLDAP Foundation and J.H. Choi of IBM Corporation, and
published in June 2006 as an Experimental RFC. Its introduction says LDAP lacked an effective and efficient
mechanism for maintaining synchronized copies of directory content. Earlier approaches, it adds, could fail
to reach a reasonable level of convergence, needed pre-arranged synchronization agreements, required
servers to keep histories of changes, or were overly chatty
([RFC 4533 §1.1](https://www.rfc-editor.org/rfc/rfc4533.html#section-1.1)).

</details>

| Choice | Options | Harbor's |
|---|---|---|
| how the consumer keeps up | `refreshOnly`: poll on a schedule; `refreshAndPersist`: one search stays open and changes arrive as they happen | `refreshAndPersist` |
| who takes writes | one provider, read-only consumers that answer writes with a referral; or several providers (multi-provider) | ldap1 only |
| what is sent | whole entries (syncrepl), or only the changes from a log (delta-syncrepl) | whole entries |

Each change carries a **change sequence number** (CSN), a time stamp with a server number in it. The
consumer remembers the newest it has, in `contextCSN`, so after a break it asks only for what it missed.
Equal `contextCSN` values on two servers mean they are in step, which is the simplest health check
there is.

A copy isn't a backup. Replication copies a mistake as fast as a fix: delete `ou=sudoers` on ldap1 and
ldap2 loses it a moment later. Backups are a separate job, under "Running it day to day".

```show
title: "ldap2 joins, catches up, and stays read-only"
text: "Step through the replication of ldap-directory-replication: the consumer's search, a new joiner, and a write sent to the wrong server."
simplifies: "The refresh sends one message per entry; it is drawn as one. TLS and the binds are drawn as one line."
scene:
  type: ladder
  from: "ldap-directory-replication, OpenLDAP 2.6.10: syncprov on ldap1, olcSyncrepl on ldap2"
  parties: [{ws1: "ws1"}, {ldap1: "ldap1 (provider)"}, {ldap2: "ldap2 (consumer)"}]
simulate:
  - caption: "ldap2 connects to ldap1, insists on StartTLS (starttls=critical) and binds as cn=replicator, which may read every entry and every hash."
    send: [{from: ldap2, to: ldap1, label: "StartTLS, bind cn=replicator"}, {from: ldap1, to: ldap2, label: "success (0)"}]
  - caption: "It searches dc=harbor,dc=test with the Sync request control, refreshAndPersist. Refresh: every entry comes across, then ldap1's contextCSN."
    send: [{from: ldap2, to: ldap1, label: "search + Sync refreshAndPersist"}, {from: ldap1, to: ldap2, label: "entries, then refreshDone"}]
    mark: {ldap2: "contextCSN = ldap1's"}
  - caption: "Both servers printed contextCSN 20261225064833.855491Z#000000#000#000000 in the lab: in step. The search stays open."
    mark: {ldap1: "search open"}
  - caption: "The administrator adds frank on ldap1. syncprov sends the new entry down ldap2's open search at once."
    send: [{from: ws1, to: ldap1, label: "addRequest uid=frank"}, {from: ldap1, to: ldap2, label: "Sync: add uid=frank"}]
  - caption: "frank changes his shell on ldap2 by mistake. ldap2 doesn't apply it: it answers with a referral to ldap1, from olcUpdateRef."
    send: [{from: ws1, to: ldap2, label: "modifyRequest uid=frank"}, {from: ldap2, to: ws1, label: "referral (10): ldap://ldap1"}]
    mark: {ldap2: "read-only"}
  - caption: "Outcome: one server takes writes, the copy follows within moments and sends writers to the provider, and equal contextCSN values prove the two agree."
```

```quiz
question: "ldap1's contextCSN is newer than ldap2's, and stays so for an hour while changes are made. What is the first thing to check?"
choices:
  - text: "Nothing: contextCSN always differs a little"
    why: "With refreshAndPersist, a change reaches the consumer within moments; an hour behind means it stopped."
  - text: "Whether ldap2's replication connection works: its log, the replicator's bind over TLS, and the replicator's read access"
    correct: true
    why: "A consumer that can't connect, can't bind or can't read silently stops; its clients then get old answers."
  - text: "Whether ldap2 refused writes"
    why: "Refusing writes is what a consumer should do; it has nothing to do with falling behind."
```

```quiz
question: "Why does Harbor's design give the replication account read on userPassword when no other service account has it?"
choices:
  - text: "So ldap2 can check passwords when SSSD binds to it"
    correct: true
    why: "A consumer checks binds against its own copy of each hash, so it must copy them. That makes the replicator's password a key to every hash."
  - text: "Replication fails without read on every attribute of the configuration"
    why: "It is about the data's userPassword, which the consumer needs for binds."
  - text: "It doesn't need it; it is given by mistake"
    why: "Without the hashes, every password bind on ldap2 would fail."
```

<details class="deeper"><summary>Going deeper: more than one provider, and other choices</summary>

**Multi-provider.** Several servers each take writes and replicate to each other: `olcMultiProvider`
on each database, and on each server its own `olcServerID`, a number from 0 to 4095 ([slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)).
The server ID is part of every CSN, so changes made on different servers can be told apart (Administrator's
Guide §18). The Guide is blunt about the cost: it "breaks the data consistency guarantees of the
directory model", and after a network partition, where both halves took writes, "reconciliation will be
a pain".

It also says that it has nothing to do with load balancing: every write still goes to every
server. A middle way it describes, **mirror mode**, runs two providers but sends writes to one at a time.

**Delta-syncrepl.** Plain syncrepl sends whole entries; change one attribute on many entries and every
consumer receives every entry again. Delta-syncrepl keeps a change log on the provider, with the
**accesslog** overlay, and sends only the changes; a consumer too far behind falls back to plain syncrepl
(Administrator's Guide §18). The Guide also notes that `slapadd` stamps entries with server ID 000 when they
have none, which isn't valid for multi-provider.

**Replicating part of the tree.** `olcSyncrepl` names a `searchbase`, a filter and attributes, so a
branch office's copy can hold only what that office needs. That is the "replicated to some servers and
not others" reason to split a tree, from Decision 1.

</details>

## Running it day to day

A directory that works today needs to be watched so it still works next month. Four habits cover most of
it.

**Logs.** slapd logs by level, `olcLogLevel`, a sum of named levels ([slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)). `stats` (256),
one line per connection and operation, is the level the Administrator's Guide recommends for
production; turning logging off means you can't see when a problem began (Administrator's Guide,
"Tuning"). The lab sets `stats` on ldap1, which is how `ldap-directory-sssd` shows each bind's DN and
strength.

**Indexes.** Without an index on an attribute, a search filtering on it reads every entry. `olcDbIndex`
lists the attributes slapd keeps indexes for and the kind, such as `eq` for equality
([slapd-mdb(5)](https://www.openldap.org/software/man.cgi?query=slapd-mdb&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)); `ldap-directory-sudo` adds `sudoUser` and `sudoHost`. Index what clients filter on:
`uid`, `uidNumber`, `gidNumber`, `memberUid` for SSSD. In OpenLDAP 2.6, a search on an attribute with no
equality index logs `<= mdb_equality_candidates: (ATTRIBUTE) not indexed` only at the `filter` level
(32), not at `stats` (OpenLDAP's back-mdb source, `filterindex.c`), so turn `filter` on for a while to
find them.

**Monitoring.** The **monitor** backend publishes slapd's own counters as entries under `cn=Monitor`:
connections, operations by kind, threads, databases. Its access should be limited to administrators and
monitoring agents (Administrator's Guide, "Monitoring").

**Who changed what.** `modifiersName` keeps only the last change. The **auditlog** overlay writes every
change to a file as LDIF; the **accesslog** overlay records operations in a database of their own, which
can be searched with LDAP (Administrator's Guide §12.1, §12.2).

**Backups.** `slapcat` writes a database out as LDIF, with every user and operational attribute, and
it is "always safe" to run it on an `mdb` database while slapd runs ([slapcat(8)](https://www.openldap.org/software/man.cgi?query=slapcat&apropos=0&sektion=8&manpath=OpenLDAP+2.6-Release&format=html)); the manual page asks
for slapd to be stopped, or at least not read-write, for other backends, to ensure consistency, but
doesn't say why mdb is different. Two files make a backup: `slapcat -n 0` for `cn=config`,
`slapcat -n 1` for the data. `slapadd` loads them into a stopped, empty server.

```show
title: "What slapd writes when alice signs in"
text: "Step through slapd's stats log on ldap1 while alice signs in to srv1, and read each field."
simplifies: "Five lines of the lab's log, with the time stamp and the syslog prefix (Dec 23 22:56, ldap1 slapd[499]) cut; the searches are left out by the grep."
scene: {type: terminal, host: "root@ldap1: ~", prompt: "#", from: "ldap-directory-sssd, OpenLDAP 2.6.10 on ldap1, olcLogLevel stats, Task 2"}
simulate:
  - caption: "The lab filtered slapd's log for binds. The first line is the administrator setting up the lab: op=1 after StartTLS, ssf=256."
    run:
      cmd: journalctl -u slapd --since '-5 min' | grep -E 'BIND dn=' | tail -5
      out: |
        conn=1003 op=1 BIND dn="cn=admin,dc=harbor,dc=test" mech=SIMPLE bind_ssf=0 ssf=256
      hl: {"conn=1003": info}
  - caption: "SSSD on srv1 binds as its service account to look alice up. Each bind is logged as it arrives (method=128, a simple bind) and when it's done."
    run:
      out: |
        conn=1004 op=2 BIND dn="cn=sssd,ou=services,dc=harbor,dc=test" method=128
        conn=1004 op=2 BIND dn="cn=sssd,ou=services,dc=harbor,dc=test" mech=SIMPLE bind_ssf=0 ssf=256
      hl: {"cn=sssd,ou=services,dc=harbor,dc=test": ok}
  - caption: "Then a second connection binds as alice, with the password she typed: that bind is the password check. Its success is her login."
    run:
      out: |
        conn=1005 op=2 BIND dn="uid=alice,ou=people,dc=harbor,dc=test" method=128
        conn=1005 op=2 BIND dn="uid=alice,ou=people,dc=harbor,dc=test" mech=SIMPLE bind_ssf=0 ssf=256
      hl: {"uid=alice,ou=people,dc=harbor,dc=test": ok, "ssf=256": ok}
  - caption: "Outcome: conn= ties the lines of one connection together, op= counts its operations from 0, dn= says who, and ssf= proves TLS. That is what stats buys you."
```

```quiz
question: "SSSD lookups on srv1 got slow after Harbor added 20,000 contractor entries. What would you check on ldap1 first?"
choices:
  - text: "Whether the attributes SSSD filters on, such as uid and memberUid, are in olcDbIndex"
    correct: true
    why: "Without an index, each lookup reads every entry. Turn on the filter log level for a while to see which attributes are searched unindexed."
  - text: "Whether olcSizeLimit is above 20,000"
    why: "SSSD asks for one user or group at a time; the size limit isn't what slows a single lookup."
  - text: "Whether replication is on"
    why: "Replication doesn't slow searches on the provider; missing indexes do."
```

```quiz
question: "Someone deleted ou=sudoers on ldap1 at 14:00. ldap2 has no copy either. What lets you put it back?"
choices:
  - text: "ldap2's replication log"
    why: "ldap2 applied the delete as soon as it happened; a copy isn't a backup."
  - text: "Last night's slapcat -n 1 LDIF: take the ou=sudoers subtree from it and add it back on ldap1, which then replicates it"
    correct: true
    why: "A slapcat backup holds every entry as it was; ldap1 is the one that takes writes, and ldap2 follows."
  - text: "modifiersName on the deleted entries"
    why: "The entries are gone, and with them their operational attributes."
```

<details class="deeper"><summary>Going deeper: the log levels</summary>

`olcLogLevel` takes names or numbers, and they add up ([slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)):

| Level | Name | Logs |
|---|---|---|
| 1 | trace | function calls |
| 2 | packets | packet handling |
| 4 | args | heavy trace with arguments |
| 8 | conns | connection management |
| 16 | BER | the encoded packets |
| 32 | filter | search filter processing, the unindexed-attribute messages among it |
| 64 | config | configuration processing |
| 128 | ACL | access-rule processing: which rule and clause decided |
| 256 | stats | connections and operations, with their results |
| 512 | stats2 | the entries sent |
| 1024 | shell | the shell backends |
| 2048 | parse | entry parsing |
| 16384 | sync | replication, provider and consumer |
| 32768 | none | only messages logged at no particular level |

`ACL` (128) is the one to turn on, briefly, when you can't see why a rule allows or refuses something: it
logs every rule slapd tries. `sync` (16384) shows a consumer's refresh and each change it applies. All
of them, `stats` aside, are too noisy to leave on.

</details>

## The client side: SSSD settings an administrator tunes

Most of a directory's users never talk to it directly: SSSD does, on their behalf, on every server. It
is the client that serves and caches the information in the remote directory, and it lets users who have
logged in before authenticate when the servers are unreachable, if their passwords are cached (SSSD
documentation).

A useful way to read SSSD's settings (this lesson's framing, not SSSD's own) is as a trade-off between **freshness**
(how fast a revoked account or group change takes effect) and **availability** (whether logins keep working
if the directory goes dark). Most settings below lean toward one side; the defaults are SSSD's own ([sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html), sssd-ldap(5)), and
`ldap-directory-sssd` sets the connection, the service account and `cache_credentials`, keeping the rest:

| Setting | Default | Decides |
|---|---|---|
| `entry_cache_timeout` | 5400 s | how long a cached user or group counts as fresh |
| `cache_credentials` | false | whether SSSD keeps a hash of passwords that worked, for offline logins |
| `offline_credentials_expiration` | 0, no limit | how many days after the last online login a cached password still works |
| `offline_failed_login_attempts` | 0, no limit | wrong offline passwords allowed before SSSD waits `offline_failed_login_delay` (5 minutes) |
| `account_cache_expiration` | 0, keep forever | days after the last login before a cached user is removed |
| `ldap_search_timeout` | 6 s | how long a search may take before SSSD answers from the cache and goes offline |
| `ldap_network_timeout` | 6 s | how long to wait for a connection to a server |
| `failover_primary_timeout` | 31 s | how soon SSSD tries the first server in `ldap_uri` again after failing over |
| `ldap_access_filter` | none | with `access_provider = ldap`, an LDAP filter a user must match to log in |
| `ldap_tls_reqcert` | hard | whether a bad server certificate ends the connection |

Note two pairs. `offline_credentials_expiration` and `offline_failed_login_attempts` both default to no
limit, so a server cut off from the directory accepts a leaver's last good password for ever, and
doesn't slow anyone guessing at it. And `ldap_access_filter` and `access_provider = simple`, which
`ldap-directory-sssd` uses, both answer "may this person log in here?": the first with a filter in the
directory, the second with a list of groups on the server.

**The tools.** `sssctl` asks a running SSSD what it is doing (SSSD's `sssctl` source):

| Command | Answers |
|---|---|
| `sssctl domain-status harbor` | is the domain online or offline (`--online`), which server is in use (`--active-server`), which it found (`--servers`) |
| `sssctl user-checks bob` | runs the same lookups and PAM checks as a login, without one |
| `sssctl user-show bob` | what the cache holds about bob, and when it expires |
| `sssctl cache-expire -E` | marks every cached entry out of date, as `sss_cache -E` does |
| `sssctl config-check` | checks `sssd.conf` for mistakes before a restart |
| `sssctl debug-level 6` | raises the log detail without a restart |

SSSD logs one file per process under `/var/log/sssd`, such as `sssd_harbor.log` for the domain
(sssd.io, "Troubleshooting basics"), at `debug_level` 2, serious failures, by default ([sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)).
Level 6 is SSSD's suggested starting point when something fails. SSSD can also hand `sshd` the public
keys stored in a user's entry: `AuthorizedKeysCommand /usr/bin/sss_ssh_authorizedkeys`
(sss_ssh_authorizedkeys(1)), so keys follow the person like passwords do.

```show
title: "Which SSSD tool answers which question?"
text: "Step through four questions an administrator asks about a server's sign-ins, and the tool for each."
simplifies: "One tool per question; each prints more than the column says."
scene:
  type: table
  from: "ldap-directory-sssd, SSSD 2.10.1 on srv1 and srv2: sssctl and its subcommands"
tables:
  "questions":
    columns: [question, tool]
    rows:
      - ["Is srv1 talking to a directory?", ""]
      - ["Why was bob refused on srv2?", ""]
      - ["Is dave's group list stale?", ""]
      - ["Did I break sssd.conf?", ""]
simulate:
  - caption: "Is srv1 online, and to which server? domain-status with --online and --active-server says Online or Offline and names the server in use: with ldap1 out of reach and both servers in ldap_uri, as in ldap-directory-replication, it should name ldap2."
    tables: {"questions": {set: [["Is srv1 talking to a directory?", "sssctl domain-status harbor"]]}}
    mark: {"questions": {"Is srv1 talking to a directory?": ok}}
  - caption: "Why was a login refused? user-checks runs the account and PAM checks a login would, and says which one said no, such as srv2's group rule."
    tables: {"questions": {set: [["Why was bob refused on srv2?", "sssctl user-checks bob"]]}}
    mark: {"questions": {"Why was bob refused on srv2?": ok}}
  - caption: "Is the cache out of date? user-show prints the cached entry and its expiry; cache-expire, or sss_cache, makes the next lookup ask the directory."
    tables: {"questions": {set: [["Is dave's group list stale?", "sssctl user-show dave"]]}}
    mark: {"questions": {"Is dave's group list stale?": ok}}
  - caption: "Before a restart, config-check reads sssd.conf and reports mistakes, so a typo doesn't stop every directory login on the server."
    tables: {"questions": {set: [["Did I break sssd.conf?", "sssctl config-check"]]}}
    mark: {"questions": {"Did I break sssd.conf?": ok}}
  - caption: "Outcome: ask SSSD before guessing. Online or not, what is cached, and which check refused: each has a command, and the logs under /var/log/sssd say the rest."
```

```quiz
question: "Harbor's security team says a laptop lost on a train must stop accepting a leaver's password within a week, even if it never reaches the directory again. Which setting does that?"
choices:
  - text: "entry_cache_timeout = 604800"
    why: "That makes cached entries stale, but offline SSSD still answers from stale entries and cached passwords."
  - text: "offline_credentials_expiration = 7"
    correct: true
    why: "It counts days since the last successful online login; after that, the cached password no longer works offline (sssd.conf(5))."
  - text: "cache_credentials = false"
    why: "That stops offline logins altogether, for everyone, from the first outage: more than was asked."
```

```quiz
question: "After ldap1 fails, logins on srv1 still work. How do you prove they are going to ldap2 and not coming from the cache?"
choices:
  - text: "getent passwd frank works, so it must be ldap2"
    why: "An offline SSSD answers cached entries too; a working lookup doesn't say where it came from."
  - text: "sssctl domain-status harbor --online --active-server: Online, with ldap2 as the active server"
    correct: true
    why: "Offline means the cache; online with ldap2 named means the failover worked."
  - text: "Check ldap2's contextCSN"
    why: "That says ldap2 has the data, not that srv1 is using it."
```

## Summary

- Branch the tree by kind of entry and keep site, department and role in attributes, because a move changes an entry's DN and every place that stored the old one then points at nothing.
- An entry's object classes decide which attributes it must and may have, and the server refuses anything else; your own attributes need object identifiers under your organization's own number.
- Unix numbers must be unique across the directory, must not collide with local accounts, and are never reused, because files belong to the number.
- A search is a base, a scope and a filter, and text typed by a user must be escaped before it goes into a filter.
- slapd uses the first access rule whose target matches and, inside it, the first clause that matches the client, so special rules come before general ones; if nothing matches, access is denied.
- Passwords need three protections on the wire: TLS with the certificate checked, a minimum strength set on the server, and one service account per program.
- A consumer keeps a copy of the provider in step, and equal context CSNs show that it is; a copy repeats mistakes too, so backups are a separate job.
- SSSD's settings trade freshness against availability: how fast a change takes effect, against whether logins keep working when the directory is down.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Directory Information Tree (DIT) | the whole tree of entries a server holds | Concepts for this lesson |
| Relative distinguished name (RDN) | the first part of a DN: the entry's name among its siblings | Concepts for this lesson |
| Overlay | a plug-in on an OpenLDAP database that adds behavior | Concepts for this lesson |
| Structural class | the object class that says what an entry is; each entry has exactly one structural class chain | Decision 2: what an entry may hold |
| Auxiliary class | an object class that adds extra attributes to an entry of any kind | Decision 2: what an entry may hold |
| Object identifier (OID) | a dotted number, unique worldwide, that names an attribute type or object class | Your own attributes: object identifiers and names |
| Scope | how far below the base a search looks: the base only, its children, or everything | Decision 3: finding entries |
| Referral | a result that carries the LDAP URLs of other servers to ask instead | Referrals |
| Access level | how much a client gets from a rule; each level includes the ones before it | Decision 4: who may read and change what |
| Service account | the account one program binds as, with its own password and its own rules | Decision 5: protecting the conversation |
| Provider and consumer | the server that takes the changes, and the server that searches it to keep a copy | Decision 6: copies, and keeping them in step |
| Change sequence number (CSN) | a time stamp with a server number in it, carried by each change | Decision 6: copies, and keeping them in step |

## Check your understanding

1. Harbor opens an office in Leeds and Alice moves there. In a tree split by site, what has to change, and
   what breaks until it does?

   <details class="deeper"><summary>Answer</summary>

   Her entry moves to the Leeds branch with a ModifyDN, so her DN changes. Every group, rule or
   application that stored her old DN points at nothing until it is updated, unless refint does it. In a
   flat tree only an attribute changes.

   </details>

2. A search with base `ou=people,dc=harbor,dc=test`, scope `one` and filter `(uid=alice)` returns nothing,
   yet alice exists. Name one reason that fits.

   <details class="deeper"><summary>Answer</summary>

   Her entry isn't directly under `ou=people` (scope `one` doesn't look deeper), or the client may not read
   it: the access rules decide what a search sees, and an entry the client may not read simply isn't
   returned.

   </details>

3. The helpdesk must reset passwords but never read a hash. Why isn't `by group.exact="cn=pwreset,…"
   write` on `userPassword` enough, and what is?

   <details class="deeper"><summary>Answer</summary>

   Levels include the ones below them, so `write` includes `read`: the helpdesk could read every hash.
   The privilege set `=w` gives write alone ([slapd.access(5)](https://www.openldap.org/software/man.cgi?query=slapd.access&sektion=5&manpath=OpenLDAP+2.6-Release)).

   </details>

4. A server's SSSD is set up with `ldap_tls_reqcert = never` "to get it working". What did that turn
   off, and what should be fixed instead?

   <details class="deeper"><summary>Answer</summary>

   The check that the server's certificate is signed by a trusted CA and names the server. Without it,
   anyone in the path can pose as the directory and collect passwords. Fix the trust (install the CA) or
   the name (use the name the certificate holds).

   </details>

5. Harbor has ldap1 and a consumer, ldap2. Name one thing the second server protects against and one it
   doesn't.

   <details class="deeper"><summary>Answer</summary>

   It protects against ldap1 failing: clients with both servers in `ldap_uri` keep working. It doesn't
   protect against a mistake: a deleted branch is deleted on ldap2 a moment later. That needs a backup,
   such as `slapcat`.

   </details>

## Where you'll see this

`ldap-directory-tree` (the tree, LDIF, schema and searches), `ldap-directory-protect` (TLS, the SSF,
the access rules and the service account), `ldap-directory-sssd` (SSSD's settings, its cache and the
stats log), `ldap-directory-sudo` (adding a schema, indexes), `ldap-directory-replication` (syncrepl,
`contextCSN`, a referral, and the replication account's read), `ldap-troubleshooting`.

## Reference

- [RFC 4511](https://www.rfc-editor.org/rfc/rfc4511.html): search's base, scope and filter (§4.5.1), ModifyDN
  (§4.9), referrals (§4.1.10), StartTLS (§4.14), result codes (Appendix A)
- [RFC 4512](https://www.rfc-editor.org/rfc/rfc4512.html): the directory tree, DNs and RDNs (§2), structural,
  auxiliary and abstract object classes (§2.4), OIDs and descriptors (§1.4), attribute type definitions
  (§4.1.2)
- [RFC 2595](https://www.rfc-editor.org/rfc/rfc2595.html) (§7, why STARTTLS over separate secure ports, for IMAP
  and POP3; Decision 5) and [RFC 8314](https://www.rfc-editor.org/rfc/rfc8314.html) (§3 and Appendix A, the later preference for implicit
  TLS on email protocols, and why); neither covers LDAP
- [OpenLDAP 2.4 Administrator's Guide, replication](https://www.openldap.org/doc/admin24/replication.html):
  "Replacing Slurpd," slurpd's origin at the University of Michigan, its replog, what it lacked and
  syncrepl adds
- [slapd.access(5)](https://www.openldap.org/software/man.cgi?query=slapd.access&sektion=5&manpath=OpenLDAP+2.6-Release)
  and [OpenLDAP 2.6 Administrator's Guide, access control](https://www.openldap.org/doc/admin26/access-control.html):
  first-match evaluation, the stop, continue and break controls, specific rules first
- [slapo-memberof(5)](https://www.openldap.org/software/man.cgi?query=slapo-memberof&sektion=5&manpath=OpenLDAP+2.6-Release):
  maintenance is local and not replicated; consumers need their own instance
- [rfc2307bis draft](https://datatracker.ietf.org/doc/draft-howard-rfc2307bis/): expired individual draft; its
  text defines posixGroup as auxiliary
- [RFC 4513](https://www.rfc-editor.org/rfc/rfc4513.html): the simple bind with a password (§5.1.3), the server identity check
  (§3.1.3)
- [RFC 4515](https://www.rfc-editor.org/rfc/rfc4515.html): filter syntax, the `&`, `|`, `!` operators and
  escaping (§3)
- [RFC 4517](https://www.rfc-editor.org/rfc/rfc4517.html): `caseIgnoreMatch` (§4.2.3), Directory String
  (§3.3.6)
- [RFC 4519](https://www.rfc-editor.org/rfc/rfc4519.html): `groupOfNames`, `member`, `uid`, `cn`, `sn`, `ou`,
  `dc`, `l`
- [RFC 4520](https://www.rfc-editor.org/rfc/rfc4520.html): OIDs under IANA Private Enterprise Numbers
  (§3.1), `x-` names for private use (§3.4); [RFC 5612](https://www.rfc-editor.org/rfc/rfc5612.html): enterprise
  number 32473 for documentation; [IANA Private Enterprise Numbers](https://www.iana.org/assignments/enterprise-numbers/)
- [RFC 4530](https://www.rfc-editor.org/rfc/rfc4530.html): `entryUUID`; [RFC 4533](https://www.rfc-editor.org/rfc/rfc4533.html):
  the Content Synchronization operation, its authors and date, and what earlier approaches lacked (§1, §1.1); [RFC 2849](https://www.rfc-editor.org/rfc/rfc2849.html): LDIF and `modrdn`
- [RFC 2798](https://www.rfc-editor.org/rfc/rfc2798.html): `inetOrgPerson` and `departmentNumber`
- [RFC 2307](https://www.rfc-editor.org/rfc/rfc2307.html): `posixAccount`, `shadowAccount`, `posixGroup` and
  `memberUid`; its author, date, Experimental status and motivation (§1, Introduction)
- [Debian Policy §9.2.2, UID and GID classes](https://www.debian.org/doc/debian-policy/ch-opersys.html#uid-and-gid-classes)
- [slapd.access(5)](https://www.openldap.org/software/man.cgi?query=slapd.access&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html):
  the rule syntax, `self`, `anonymous`, `users`, `group`, the access levels, privilege sets such as `=w`,
  first-match order and the defaults
- [slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html):
  `olcSecurity`, `olcLocalSSF`, `olcLogLevel`, `olcServerID`, `olcMultiProvider`, `olcAttributeTypes`,
  `olcTLSCertificateFile`
- [slapd-mdb(5)](https://www.openldap.org/software/man.cgi?query=slapd-mdb&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release):
  `olcDbIndex`; [back-mdb filterindex.c (OpenLDAP 2.6)](https://github.com/openldap/openldap/blob/OPENLDAP_REL_ENG_2_6/servers/slapd/back-mdb/filterindex.c):
  the "not indexed" message and its log level
- [slapcat(8)](https://www.openldap.org/software/man.cgi?query=slapcat&apropos=0&sektion=8&manpath=OpenLDAP+2.6-Release&format=html):
  `-n`, `-l`, and safety on `mdb` while slapd runs
- [slappasswd(8)](https://www.openldap.org/software/man.cgi?query=slappasswd&apropos=0&sektion=8&manpath=OpenLDAP+2.6-Release&format=html):
  `{SSHA}`, the default hash
- [slapo-memberof(5)](https://www.openldap.org/software/man.cgi?query=slapo-memberof&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)
  and [slapo-dynlist(5)](https://www.openldap.org/software/man.cgi?query=slapo-dynlist&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html):
  the two ways to get `memberOf`, nesting and the trade-offs
- [OpenLDAP Software 2.6 Administrator's Guide](https://www.openldap.org/doc/admin26/): overlays (§12:
  accesslog, auditlog, dyngroup, refint), replication (§18), [Tuning](https://www.openldap.org/doc/admin26/tuning.html),
  [Monitoring](https://www.openldap.org/doc/admin26/monitoringslapd.html), access control and schema
- [openssl-x509(1)](https://docs.openssl.org/3.0/man1/openssl-x509/): `-enddate`;
  [openssl-s_client(1)](https://docs.openssl.org/3.0/man1/openssl-s_client/): the certificate a server presents
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): the cache and
  offline settings, `debug_level`, `failover_primary_timeout`, `min_id`, `max_id`;
  [sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html): `ldap_schema`,
  `ldap_group_nesting_level`, `ldap_referrals`, `ldap_access_filter`, the timeouts,
  `ldap_id_use_start_tls`, `ldap_tls_reqcert`
- [sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html) and
  [its commands in SSSD's source](https://github.com/SSSD/sssd/blob/master/src/tools/sssctl/sssctl.c);
  [SSSD troubleshooting basics](https://sssd.io/troubleshooting/basics.html): log files and debug levels;
  [sss_ssh_authorizedkeys(1)](https://manpages.debian.org/trixie/sssd-common/sss_ssh_authorizedkeys.1.en.html)
- [SSSD documentation](https://sssd.io/docs/introduction.html): SSSD as the client that serves and caches
  the directory's information, and offline authentication with cached passwords
- [memberOf attribute (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/adschema/a-memberof):
  Active Directory's own `memberOf`
