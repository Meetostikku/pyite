# Who are you, and what may you do? The identity map

## Introduction

**What this area is about.** Every sign-in answers two questions: who are you, and what may you do?
Without planning, each server, web application and router keeps its own list of users and passwords, so
a person has an account on every one of them. When that person leaves, someone has to find and remove
each account, and one forgotten account keeps access it shouldn't. The Identity area is about the other
way: **one account per person, kept in one place, used by every system**, and about the protocols that
make that work. "The big picture", right after this Introduction, walks through one leaver's last day
both ways.

**What a directory and LDAP are.** The one place is a **directory**: a database of people, groups and
computers, organized as a tree. Systems read and change it with the Lightweight Directory Access Protocol
(LDAP), version 3 today, whose specification is a set of Requests for Comments (RFCs) that starts with the
road map in RFC 4510. A Linux server asks it through the System Security Services Daemon (SSSD); identity
providers and authentication, authorization and accounting (AAA) servers ask it for web applications and
routers. That is why the area starts by running one.

**Where it came from.** The X.500 directory standard came with its own protocol, the Directory Access
Protocol (DAP). In July 1993, RFC 1487 (by W. Yeong of Performance Systems International, T. Howes of the
University of Michigan, and S. Kille of the ISODE Consortium) defined LDAP "to provide access to the
Directory while not incurring the resource requirements" of DAP
([RFC 1487](https://www.rfc-editor.org/rfc/rfc1487.html)). Its aim was simple management and browser
applications.

Tim Howes described the problem behind it in a technical report dated July 27, 1995, from the University
of Michigan's Center for Information Technology Integration. DAP was a full Open Systems Interconnection
(OSI) protocol, with much functionality most applications never used. It needed more code and computing
horsepower than the more common Transmission Control Protocol and Internet Protocol (TCP/IP) stacks, which made it hard to run on smaller machines such as the
PC and the Macintosh, and its implementations typically needed an involved customization process, which
had limited the acceptance of X.500. LDAP was designed to take some of that burden off directory clients,
building on similar ideas in two earlier protocols ([Howes, 1995, §1](https://www.openldap.org/pub/umich/ldap.pdf)).

The Michigan team gave its implementation three goals: a freely available reference implementation of the
protocol, LDAP clients on a wide variety of platforms, and access to the university's own campus X.500
directory. Their server, ldapd, was based on the ISODE package and used its
OSI stack and DAP client library to access X.500. The report says the work was
supported by the National Science Foundation ([Howes, 1995, §5 and §9](https://www.openldap.org/pub/umich/ldap.pdf)).

**Two servers from the same early work.** Kurt Zeilenga's keynote at OpenLDAP Developers' Day in San
Francisco in 2003 puts U-Mich LDAP 3.3, from April 1996, in OpenLDAP's pre-history. NetBoolean planned to
host e-mail services for businesses, found commercial solutions too expensive, and used open-source
software, U-Mich LDAP among it. NetBoolean sponsored the OpenLDAP Foundation and Project in August 1998,
and OpenLDAP 1.0 was released that month
([Zeilenga, 2003](https://mail.openldap.org/conf/odd-sfo-2003/kurt-keynote.pdf)).

The 389 Directory Server project dates back to 1996, when Netscape hired Tim Howes and his colleagues Mark
Smith and Gordon Good from the University of Michigan. Red Hat acquired the Netscape Directory Server in
December 2004 and open sourced the whole product on 12/1/2005 as Fedora Directory Server 1.0; the 389
Directory Server 1.2.1 release of August 17, 2009 was the first branded 389
([389 Directory Server, History](https://www.port389.org/docs/389ds/FAQ/history.html)).

**Where it's used today.** SSSD's own documentation calls it the client component of centralized identity
management solutions such as FreeIPA, 389 Directory Server, Microsoft Active Directory and OpenLDAP, and
says Active Directory also uses an LDAP server ([SSSD documentation](https://sssd.io/docs/introduction.html)).
FreeIPA, also known as Red Hat Identity Management, keeps all its data in 389 Directory Server, a
multi-master LDAPv3 directory ([FreeIPA, About](https://www.freeipa.org/page/About)). Web sign-in sits on
top rather than replacing it: Keycloak, the identity provider in `id-sso`, can federate existing user
databases and supports LDAP and Active Directory
([Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html)).

**Where this lesson fits.** This is the first lesson of the Identity area and of its first module,
`id-ldap`. It draws the area's whole map once, so that each later module (`id-kerberos`, `id-ad`,
`id-sso`, `id-aaa` and `id-operations`) has a place on it, then looks closely at LDAP, the protocol in
the middle. Next, `ldap-reading-design` makes the design decisions, and the six labs from
`ldap-directory-tree` to `ldap-directory-replication` build one office's directory, with
`ldap-troubleshooting` at the end.

## Before you start

This area builds on lessons you have already done, and doesn't teach them again:

- `users-reading-directory`: why accounts live in a directory, the Name Service Switch (NSS) and `getent`,
  what an LDAP entry, a search and a bind are, and the role and cache of the System Security Services Daemon (SSSD). This module starts from there.
- `users-accounts-sudo` and `users-permissions-modes`: local accounts, groups, sudo rules and file
  permissions on one Linux server.
- `services-reading-management-plane`: logging in to routers, and the three A's of AAA. The `id-aaa`
  module, later in this area, builds on it.

The lesson also assumes you know what a Transmission Control Protocol (TCP) connection and a port are, and
that Transport Layer Security (TLS) encrypts a connection and lets a client check the server's certificate.

You will need a Linux shell, SSH and an editor such as `nano` or `vim`, as in the Linux area.

## The big picture

Harbor Logistics, the small company in this area's labs, has about thirty people, a handful of Linux
servers, some internal web applications and the routers and switches that join its offices. Alice works in
the office, Bob runs the servers, Carol is on the helpdesk and Dave is a contractor. Each of them signs in
many times a day: to a server over SSH, to the wiki in a browser, and, for Bob, to a router's command line.

Without any planning, each of those systems keeps its own list of users and passwords. Bob has one account
on every server, another on each web application and another on each router. When Dave's contract ends,
someone has to remember every place his name was typed. One forgotten account is enough for him to keep
access he shouldn't have. This area is about doing it the other way: **one account per person, kept in one
place, used by every system**, and about the protocols that make that work.

```mermaid
flowchart LR
  D["Directory<br/>(the accounts and groups)"]
  S["Linux server<br/>SSSD"] -->|LDAP, Kerberos| D
  W["Web application"] -->|OIDC or SAML| I["Identity provider"]
  I -->|LDAP| D
  R["Router or switch"] -->|RADIUS or TACACS+| A["AAA server"]
  A -->|LDAP| D
```

The picture has one store of accounts in the middle and three kinds of system around it. Each kind of
system talks to the store in its own way, for reasons you will meet module by module. This lesson draws the
whole map once, so each later module has a place on it.

It then looks closely at the protocol in the
middle of the map, the Lightweight Directory Access Protocol (LDAP), because every module of the area
leans on it: what a client and a directory say to each other, how the directory says no, and what it
tells a client about itself.

```show
title: "Dave leaves: four lists, or one"
text: "Step through Dave's last day twice: once with an account on every system, once with one account in the directory."
simplifies: "Four systems stand for every server, application and router; how each one checks a password is left out here and drawn in the card further down."
stage:
  nodes:
    admin: {at: [60, 150], icon: "👩", label: "administrator"}
    srv1: {at: [330, 40], kind: server, label: "srv1"}
    srv2: {at: [330, 120], kind: server, label: "srv2"}
    wiki: {at: [330, 200], icon: "🌐", label: "the wiki"}
    r1: {at: [330, 280], kind: router, label: "r1"}
    dir: {at: [620, 160], kind: server, label: "directory"}
  links:
    - admin-srv1
    - admin-srv2
    - admin-wiki
    - admin-r1
    - admin-dir
    - srv1-dir
    - srv2-dir
    - wiki-dir
    - r1-dir
tables:
  "where dave can still sign in":
    columns: [system, "own list", "one directory"]
    rows:
      - [srv1, "yes", "yes"]
      - [srv2, "yes", "yes"]
      - [the wiki, "yes", "yes"]
      - [r1, "yes", "yes"]
simulate:
  - caption: "Every system has its own list of accounts, and Dave is on all four. His contract ends today."
  - caption: "The administrator works through the list she remembers: srv1, srv2 and the wiki. Each is a separate change on a separate system."
    send:
      - {from: admin, to: srv1, label: "delete dave", color: "#c92a2a"}
      - {from: admin, to: srv2, label: "delete dave", color: "#c92a2a", at: 0.6}
      - {from: admin, to: wiki, label: "delete dave", color: "#c92a2a", at: 1.2}
    tables: {"where dave can still sign in": {set: [[srv1, "no", "yes"], [srv2, "no", "yes"], [the wiki, "no", "yes"]]}}
  - caption: "r1 was set up years ago and nobody wrote it down. Dave's router login still works, and nothing anywhere says so."
    tables: {"where dave can still sign in": {set: [[r1, "yes (forgotten)", "yes"]]}}
  - caption: "Now the other way. Every system asks the directory, so the administrator makes one change there."
    send:
      - {from: admin, to: dir, label: "disable dave, once", color: "#c92a2a"}
  - caption: "The next time Dave tries any of the four, the system asks the directory and gets no."
    send:
      - {from: srv1, to: dir, label: "dave?", color: "#1c7ed6"}
      - {from: r1, to: dir, label: "dave?", color: "#1c7ed6", at: 0.4}
      - {from: dir, to: srv1, label: "no", color: "#c92a2a", at: 0.9}
      - {from: dir, to: r1, label: "no", color: "#c92a2a", at: 1.2}
    tables: {"where dave can still sign in": {set: [[srv1, "no", "no"], [srv2, "no", "no"], [the wiki, "no", "no"], [r1, "yes (forgotten)", "no"]]}}
  - caption: "Outcome: with one account in one place, the change that matters can't be forgotten on one system. How quickly every system notices is the next question: caches, further down."
```

```quiz
question: "Why is one account in a directory safer than an account on every system, even with a careful administrator?"
choices:
  - text: "A directory encrypts passwords, and the systems' own lists don't"
    why: "Local systems store password hashes too. The difference is how many places must change, not how each stores the password."
  - text: "A leaver is one change in one place, so there is no list of systems to remember and no system to forget"
    correct: true
    why: "Every system asks the same store, so the one change reaches all of them, including the router nobody wrote down."
  - text: "Systems that ask a directory never cache anything"
    why: "Most of them do cache, which is why the area measures how long a leaver keeps access."
```

## Concepts for this lesson

Every sign-in answers **two questions**, in this order:

1. **Who are you?** This is **authentication**: the system checks a proof, such as a password, a
   ticket or a signed message, that you are the person you say you are.
2. **What may you do?** This is **authorization**: now that the system knows who you are, it decides what
   you may do here, often from the groups you are in.

`services-reading-management-plane` adds a third A, **accounting**: recording what you did. The words for
the parts that answer these questions come up in every module:

| Term | What it is | Module that runs one |
|---|---|---|
| **directory** | a database of people, groups and computers, organized as a tree and read with LDAP (RFC 4511) | `id-ldap` (OpenLDAP) |
| **realm** | the set of people and services that one Kerberos server vouches for, by convention named in capitals, such as `HARBOR.TEST` (RFC 4120) | `id-kerberos` |
| **domain** | in Microsoft's Active Directory (AD), a directory, a Kerberos realm and DNS run together as one, with its own policies | `id-ad` (Samba AD) |
| **identity provider (IdP)** | a service that signs people in for web applications and tells each application who they are, with OpenID Connect or the Security Assertion Markup Language (SAML) | `id-sso` (Keycloak) |
| **relying party (RP)** or **service provider (SP)** | the web application that trusts what the identity provider says (OpenID Connect calls it a relying party, SAML a service provider) | `id-sso` |
| **AAA server** | the server a router or switch asks whether a login or a network connection may go ahead, with RADIUS (RFC 2865) or TACACS+ (RFC 8907) | `id-aaa` |

A **credential** is whatever proves who you are: a password, a key, a ticket. Where the credential is
checked, and how often it crosses the network, is what most of this area is about.

```show
title: "Who are you, or what may you do?"
text: "Step through four things that happen in this module's labs, and sort each into authentication or authorization."
simplifies: "One example per row; each lab named in the table does it in full."
scene:
  type: table
  from: "ldap-directory-tree, -sssd and -sudo (OpenLDAP 2.6.10, SSSD 2.10.1)"
tables:
  "which question?":
    columns: [what happens, question, lab]
    rows:
      - ["alice binds with Alice-2026", "", ldap-directory-tree]
      - ["srv2 lets only ops log in", "", ldap-directory-sssd]
      - ["SSSD checks bob's password", "", ldap-directory-sssd]
      - ["%helpdesk may restart nginx", "", ldap-directory-sudo]
simulate:
  - caption: "In ldap-directory-tree, alice binds to the directory with her password. The directory checks a proof of who she is: authentication."
    tables: {"which question?": {set: [["alice binds with Alice-2026", "who are you?", ldap-directory-tree]]}}
    mark: {"which question?": {"alice binds with Alice-2026": info}}
  - caption: "In ldap-directory-sssd, srv2 lets in members of ops and nobody else. alice's password is right, and she is still refused: that is authorization."
    tables: {"which question?": {set: [["srv2 lets only ops log in", "what may you do?", ldap-directory-sssd]]}}
    mark: {"which question?": {"srv2 lets only ops log in": warn}}
  - caption: "When bob signs in to srv2, SSSD binds to the directory as bob with the password he typed. A successful bind is the check: authentication again."
    tables: {"which question?": {set: [["SSSD checks bob's password", "who are you?", ldap-directory-sssd]]}}
    mark: {"which question?": {"SSSD checks bob's password": info}}
  - caption: "In ldap-directory-sudo, a rule in the directory lets the helpdesk group restart nginx on srv1 as root. sudo already knows who you are; the rule says what you may do."
    tables: {"which question?": {set: [["%helpdesk may restart nginx", "what may you do?", ldap-directory-sudo]]}}
    mark: {"which question?": {"%helpdesk may restart nginx": warn}}
  - caption: "Outcome: the same directory answers both questions. The password check is authentication; the groups it hands out drive authorization on each server."
```

```quiz
question: "carol's password is right, but srv2 refuses her SSH login. Which of the two questions said no?"
choices:
  - text: "Who are you? Her password must have been checked wrongly"
    why: "The password was right, so authentication succeeded. Something decided after that."
  - text: "What may you do? srv2 knows who she is and doesn't let her group log in"
    correct: true
    why: "Authorization comes after authentication: a server can know exactly who you are and still say no."
  - text: "Neither: SSH refuses people it hasn't seen before"
    why: "SSH asks PAM, and PAM asks SSSD. A refusal there is a decision about the person, not a first-visit rule."
```

## Three sign-ins, one account

Follow Alice through three sign-ins in one morning. All three end up asking about the same account in the
same directory, but each takes a different road there.

**On a Linux server.** Alice types `ssh alice@srv1`. srv1 has no account called alice in its own
`/etc/passwd`. Its Name Service Switch asks SSSD, which searches the directory and gets back her user
number, groups and home folder. Then Pluggable Authentication Modules (PAM), the login checks, asks SSSD whether her password is right, and
SSSD asks the directory to check it with a bind.

You saw this path in `users-reading-directory`; in this
module you build the directory and the SSSD side yourself. Later, in `id-kerberos`, the password is
replaced by a Kerberos ticket, so it never reaches srv1 at all.

**In a web application.** Alice opens the wiki in her browser. The wiki doesn't ask for her password.
It sends her browser to the company's identity provider, which signs her in (checking her password against
the directory) and sends her back with a signed message: "this is alice, she is in staff". The wiki trusts
the message because it trusts the identity provider's signature. With OpenID Connect the message is an ID
token; with SAML it is an assertion.

Signing in once at the identity provider lets her into every
application that trusts it: that is **single sign-on (SSO)**, the subject of `id-sso`.

**On a router.** Bob logs in to router r1's command line. r1 sends his name and password to a RADIUS or
TACACS+ server, which checks them against the directory and answers yes or no, often with what Bob may do
("admin" or "viewer"). With TACACS+, r1 can also ask before each command whether Bob may run it, and
report every command he ran. That is `id-aaa`.

```show
title: "One account, three ways in"
text: "Step through Alice signing in to a server, a web application and a router: every road ends at the same entry in the directory."
simplifies: "Each sign-in is cut to its main messages; TLS, the identity provider's own login page and the AAA server's shared secret are left out. Each later module draws its own sign-in in full."
stage:
  nodes:
    alice: {at: [60, 150], icon: "🧑", label: "alice"}
    srv1: {at: [300, 40], kind: server, label: "srv1 (SSSD)"}
    wiki: {at: [300, 150], icon: "🌐", label: "the wiki"}
    idp: {at: [560, 150], kind: server, label: "identity provider"}
    r1: {at: [300, 260], kind: router, label: "r1"}
    aaa: {at: [560, 260], kind: server, label: "AAA server"}
    dir: {at: [820, 150], kind: server, label: "directory"}
  links:
    - alice-srv1
    - alice-wiki
    - alice-r1
    - wiki-idp
    - r1-aaa
    - srv1-dir
    - idp-dir
    - aaa-dir
tables:
  "who answered":
    columns: [sign-in, "who are you?", "what may you do?"]
    rows: []
simulate:
  - caption: "Alice signs in to srv1 over SSH. srv1's SSSD searches the directory for uid=alice and checks her password with a bind."
    send:
      - {from: alice, to: srv1, label: "ssh alice@srv1", color: "#1c7ed6"}
      - {from: srv1, to: dir, label: "search uid=alice, bind", color: "#1c7ed6", at: 0.8}
      - {from: dir, to: srv1, label: "found, bind ok", color: "#2b8a3e", at: 1.6}
    tables: {"who answered": {set: [["srv1", "the directory (bind)", "srv1, from her groups"]]}}
  - caption: "She opens the wiki. The wiki doesn't take her password: it sends her browser to the identity provider."
    send:
      - {from: alice, to: wiki, label: "open the wiki", color: "#1c7ed6"}
      - {from: wiki, to: idp, label: "who is this? (redirect)", color: "#1c7ed6", at: 0.8}
  - caption: "The identity provider checks her password against the directory, then hands the wiki a signed message: this is alice, in staff."
    send:
      - {from: idp, to: dir, label: "bind as alice", color: "#1c7ed6"}
      - {from: dir, to: idp, label: "bind ok", color: "#2b8a3e", at: 0.8}
      - {from: idp, to: wiki, label: "signed: alice, staff", color: "#2b8a3e", at: 1.6}
    tables: {"who answered": {set: [["wiki", "the identity provider", "the wiki, from the groups in the message"]]}}
  - caption: "Bob, not Alice, may manage routers. When Alice tries r1, r1 asks the AAA server, which finds her in the directory but not in ops."
    send:
      - {from: alice, to: r1, label: "login alice", color: "#1c7ed6"}
      - {from: r1, to: aaa, label: "may alice log in?", color: "#1c7ed6", at: 0.8}
      - {from: aaa, to: dir, label: "bind, read groups", color: "#1c7ed6", at: 1.6}
      - {from: aaa, to: r1, label: "reject: not in ops", color: "#c92a2a", at: 2.4}
    tables: {"who answered": {set: [["r1", "the AAA server", "the AAA server, from her groups"]]}}
  - caption: "Outcome: three roads, one account. Change Alice's groups in the directory and all three answers change with it."
```

```quiz
question: "In the card, which system never sees Alice's password?"
choices:
  - text: "srv1"
    why: "With a password login, srv1's SSSD receives the password from PAM and binds to the directory with it. Kerberos, in id-kerberos, is what takes the password away from srv1."
  - text: "The wiki"
    correct: true
    why: "The wiki sends her to the identity provider, which takes the password, and gets back only a signed message naming her."
  - text: "The AAA server"
    why: "r1 sends the name and password to the AAA server, which checks them against the directory."
```

```quiz
question: "Harbor moves Alice from staff to ops in the directory. Which of the three sign-ins have to be changed by hand as well?"
choices:
  - text: "All three: each system keeps its own copy of her groups"
    why: "None of them keeps its own list in this design. Each reads her groups from the directory, directly or through its identity provider or AAA server."
  - text: "None: srv1, the identity provider and the AAA server all read her groups from the directory"
    correct: true
    why: "That is the point of the map. Some answers arrive late because of caches and sessions, which is the next section, but nothing is edited twice."
  - text: "Only r1, because routers can't read a directory"
    why: "r1 doesn't read the directory itself, but the AAA server does, so r1 gets the new answer without a change."
```

## One place to change, and why it still takes time

The payoff of one account is the day someone leaves or changes job. In the directory, an administrator
disables Dave's entry or takes him out of a group, once, and every system that asks the directory gets the
new answer. Identity teams call this the **joiner-mover-leaver** process: new people get access, people
who change roles get different access, and people who leave lose it. This module's labs delete a leaver;
`ldap-directory-accounts` disables one, which keeps the entry and its history.

The catch is that most systems don't ask the directory every time. They keep answers for a while, because
asking is slow and because a sign-in should still work when the directory is briefly unreachable:

- SSSD on a Linux server caches accounts, groups and even password hashes (`users-reading-directory`).
- A Kerberos ticket stays valid until it expires, typically hours (`id-kerberos`).
- A web application keeps its own session after the identity provider signed someone in (`id-sso`).

So "disabled in the directory" doesn't yet mean "no access anywhere". Each cache has a lifetime, and the
longest one decides how long a leaver can still get in. The last module, `id-operations`, measures that
time for every system in a lab and then shortens it. You meet the first cache in this module, when a
server signs someone in while its directory is down.

```show
title: "Disabled in the directory, still signed in somewhere"
text: "Step through the hours after Dave is disabled, and what each system still holds."
simplifies: "One server, one Kerberos ticket and one web session stand for every system; the lifetimes are the defaults of each product's documentation, and each Harbor lab sets its own."
stage:
  nodes:
    admin: {at: [60, 160], icon: "👩", label: "administrator"}
    dir: {at: [300, 160], kind: server, label: "directory"}
    srv1: {at: [560, 50], kind: server, label: "srv1 (SSSD cache)"}
    kdc: {at: [560, 160], kind: server, label: "Kerberos server"}
    wiki: {at: [560, 270], icon: "🌐", label: "the wiki (session)"}
    dave: {at: [820, 160], icon: "🧑", label: "dave"}
  links:
    - admin-dir
    - dir-srv1
    - dir-kdc
    - dir-wiki
    - srv1-dave
    - kdc-dave
    - wiki-dave
tables:
  "what still lets dave in":
    columns: [system, holds, "until (default)"]
    rows: []
simulate:
  - caption: "The administrator disables Dave in the directory. The directory now says no to anyone who asks."
    send: [{from: admin, to: dir, label: "disable dave", color: "#c92a2a"}]
  - caption: "srv1's SSSD looked Dave up this morning. It treats that answer as fresh for entry_cache_timeout, 5400 seconds unless set (sssd.conf(5)). With the directory reachable, SSSD still binds to check his password, so the bind is what refuses him."
    tables: {"what still lets dave in": {set: [["srv1 entry", "his account, groups", "5400 s, then it asks"]]}}
  - caption: "If srv1 can't reach the directory, SSSD checks the password against the hash it cached at his last login. offline_credentials_expiration is 0, no limit, unless set (sssd.conf(5)). ldap-directory-sssd shows such an offline login."
    tables: {"what still lets dave in": {set: [["srv1 offline", "his password hash", "no limit, unless set"]]}}
  - caption: "Dave got a Kerberos ticket at 9:00. Services check the ticket, not the directory, until it expires: MIT's krb5.conf(5) default ticket_lifetime is one day."
    send: [{from: kdc, to: dave, label: "ticket, still valid", color: "#e67700"}]
    tables: {"what still lets dave in": {set: [["Kerberos ticket", "a valid ticket", "its lifetime"]]}}
  - caption: "The wiki signed him in through the identity provider this morning. Its session cookie keeps him in until the session ends; id-sso measures how long."
    send: [{from: wiki, to: dave, label: "session cookie", color: "#e67700"}]
    tables: {"what still lets dave in": {set: [["the wiki", "a session", "the session's end"]]}}
  - caption: "Outcome: one change in the directory, and three clocks that run on after it. The longest decides when Dave is really out; id-operations measures them and shortens them."
```

```quiz
question: "Dave was disabled in the directory at noon. At 12:10 he signs in to srv1 over SSH with his password, and the directory is up. What happens?"
choices:
  - text: "He gets in: SSSD's cached entry is still fresh"
    why: "The cached entry answers who he is. With the directory reachable, SSSD still asks it to check the password with a bind, and the directory refuses."
  - text: "He is refused: SSSD checks the password with a bind, and the directory refuses a disabled account"
    correct: true
    why: "Online, the password check goes to the directory each time (cached_auth_timeout is 0 unless set). The cached hash is for when the directory can't be reached."
  - text: "He is refused because the cache is cleared the moment the directory changes"
    why: "Nothing tells SSSD that an entry changed; it notices when the cache entry expires or when someone clears it."
```

```quiz
question: "Which of these keeps working longest after a leaver is disabled, if nobody does anything else?"
choices:
  - text: "A cached SSSD entry with the directory reachable"
    why: "Online, the bind refuses the password at once."
  - text: "A cached password hash on a server that can't reach the directory, with offline_credentials_expiration left at 0"
    correct: true
    why: "0 means no limit: while that server stays offline, the hash from the last login keeps working."
  - text: "A Kerberos ticket"
    why: "A ticket is bounded by its lifetime, a day by MIT's default; the offline hash has no bound unless someone sets one."
```

<details class="deeper"><summary>Going deeper: the clocks in this module, and where each is set</summary>

Every number below is a default from the product's own manual page; the labs keep the defaults unless
they say otherwise.

| Clock | Setting | Default | What it means for a leaver |
|---|---|---|---|
| SSSD entry cache | `entry_cache_timeout` in `sssd.conf` | 5400 s (sssd.conf(5)) | groups and account details may be 90 minutes old |
| SSSD cached password, online | `cached_auth_timeout` | 0: off (sssd.conf(5)) | each login with the directory up is checked there |
| SSSD cached password, offline | `offline_credentials_expiration` | 0: no limit (sssd.conf(5)) | a server cut off from the directory accepts the last good password for ever |
| SSSD failed offline logins | `offline_failed_login_attempts` | 0: no limit (sssd.conf(5)) | guessing against the cached hash isn't slowed down unless set |
| SSSD sudo rules, changed ones | `ldap_sudo_smart_refresh_interval` | 900 s (sssd-ldap(5)) | a removed sudo rule can work for 15 minutes |
| SSSD sudo rules, all | `ldap_sudo_full_refresh_interval` | 21600 s (sssd-ldap(5)) | the whole rule set is fetched again every 6 hours |
| Kerberos ticket | `ticket_lifetime` in `krb5.conf` | 1 day (MIT krb5.conf(5)) | services accept the ticket until then |

`sss_cache -E` or `sssctl cache-expire -E` marks every cached entry out of date at once, so the next
lookup goes to the directory ([sss_cache(8)](https://manpages.debian.org/trixie/sssd-tools/sss_cache.8.en.html)). It doesn't remove the cached password hash: an offline
server still accepts it. `ldap-reading-design`, "The client side", lists the SSSD settings an
administrator tunes.

</details>

## LDAP: one conversation, many operations

Every road on the map ends at LDAP, so it is worth knowing why the protocol looks the way it does and what
a client and a directory say to each other. The X.500 directory standard came with its own protocol, the
DAP, a full OSI protocol that was hard to run on
smaller machines such as the PC. LDAP was defined in 1993 to give access to the same directory without the
resource requirements of DAP. The Introduction tells that story with its sources.

LDAP carried the protocol elements directly over TCP, bypassing much of the session and presentation
overhead of the OSI stack, wrote many values (such as names) as ordinary strings, and used a lightweight form of binary
encoding. The version in use today, LDAPv3, is specified in the RFC 4510 series, with the protocol itself in
RFC 4511.

What that design gives us is a **request and answer** conversation over one TCP connection, on port 389
for plain LDAP and 636 for LDAP inside TLS (IANA).

The client sends a request; the server sends one answer, or for a search, a
stream of entries and then an answer.

The connection carries state, namely who is currently authenticated
on it, so clients and servers must track that identity carefully. RFC 4511 defines ten kinds of request,
called **operations**, each doing one clear job on the tree:

| Operation | What it asks | Answer | RFC 4511 |
|---|---|---|---|
| Bind | "I am this distinguished name (DN, an entry's full name), here is my proof" | a result code | §4.2 |
| Unbind | "I'm done", then the client closes the connection | none | §4.3 |
| Search | "find entries under this base, in this scope, matching this filter" | the entries, then a result code | §4.5 |
| Compare | "does this entry have this attribute value?" | compareTrue (6) or compareFalse (5) | §4.10 |
| Add | "create this entry" | a result code | §4.7 |
| Delete | "remove this entry" (it must have no children) | a result code | §4.8 |
| Modify | "add, delete or replace these attribute values" | a result code | §4.6 |
| Modify DN | "rename or move this entry" | a result code | §4.9 |
| Abandon | "stop working on that earlier request" | none | §4.11 |
| Extended | anything new, named by an object identifier (OID) | a result code and a value | §4.12 |

**Extended** operations let additional operations be defined for services the protocol doesn't already
have, with predefined syntax and meaning, without changing the core ([RFC 4511 §4.12](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.12)). Each is named by an
object identifier (OID). StartTLS, which turns the connection into a TLS
connection, is one (RFC 4511 §4.14). Password Modify, which `ldappasswd` sends in `ldap-directory-tree`,
is another (RFC 3062), and so is "Who am I?", the question `ldapwhoami` asks after its bind (RFC 4532).

A connection starts anonymous. A **bind** changes who the server thinks is on the other end, for that
connection only, until the next bind or the end of the connection ([RFC 4511 §4.2.1](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.2.1)). Every later
operation is judged as that identity.

RFC 4511 §4.2.1 forbids overlapping other operations with a bind:
before processing a bind request, all uncompleted operations must either complete or be abandoned, and a
client must not send further requests until it receives the bind answer. (The RFC doesn't give a reason
in that section; the plain reading is that a bind changes who the connection is.)

So the order in
a careful client is always the same: StartTLS first, so nothing travels in the clear, then the bind, then
the work.

```show
title: "One connection, from StartTLS to unbind"
text: "Step through the search SSSD's account makes for bob in ldap-directory-protect, one LDAP message at a time."
simplifies: "The TCP and TLS handshakes are each drawn as one line; the search's attribute list and its entry are trimmed to what the lab printed."
scene:
  type: ladder
  from: "ldap-directory-protect, OpenLDAP 2.6.10: ldapsearch -ZZ as cn=sssd on ws1, Task 4"
  parties: [{ws1: "ws1 (ldapsearch)"}, {ldap1: "ldap1 (slapd)"}]
simulate:
  - caption: "ldapsearch opens a TCP connection to port 389. Nothing is protected yet, so the first LDAP message asks for TLS: the StartTLS extended request."
    send:
      - {from: ws1, to: ldap1, label: "extendedReq StartTLS",
         pdu: {proto: LDAP extendedRequest, requestName: "1.3.6.1.4.1.1466.20037"}}
      - {from: ldap1, to: ws1, label: "extendedResp success (0)"}
  - caption: "The TLS handshake runs on the same connection. ws1 checks ldap1's certificate against the CAs it trusts and the name in the URL; -ZZ means stop if that fails."
    send:
      - {from: ws1, to: ldap1, label: "TLS handshake"}
      - {from: ldap1, to: ws1, label: "TLS established, ssf=256"}
  - caption: "Inside TLS, the bind: the service account's DN and its password. From here on, the connection is cn=sssd's."
    send:
      - {from: ws1, to: ldap1, label: "bindRequest cn=sssd, simple",
         pdu: {proto: LDAP bindRequest, name: "cn=sssd,ou=services,dc=harbor,dc=test", authentication: simple}, tag: [name]}
      - {from: ldap1, to: ws1, label: "bindResponse success (0)"}
  - caption: "The search: base dc=harbor,dc=test, the default scope sub, filter (uid=bob), and two attributes asked for, uidNumber and userPassword."
    send:
      - {from: ws1, to: ldap1, label: "searchRequest (uid=bob)",
         pdu: {proto: LDAP searchRequest, baseObject: "dc=harbor,dc=test", scope: wholeSubtree, filter: "(uid=bob)", attributes: "uidNumber userPassword"}, tag: [filter]}
  - caption: "One entry comes back, with uidNumber 10002 and no userPassword: the access rules give cn=sssd nothing on that attribute, so slapd leaves it out without an error."
    send:
      - {from: ldap1, to: ws1, label: "searchResEntry uid=bob: uidNumber 10002"}
  - caption: "Then the search's own answer, the result code. A client knows a search is over only when this arrives."
    send:
      - {from: ldap1, to: ws1, label: "searchResDone success (0)"}
  - caption: "Outcome: ldapsearch sends an unbind, which gets no answer, and closes the connection. Four requests, one connection, one identity after the bind."
    send:
      - {from: ws1, to: ldap1, label: "unbindRequest"}
```

```quiz
question: "A client binds as alice, searches, then binds as bob on the same connection and searches again. As whom is the second search judged?"
choices:
  - text: "As alice: the first bind of a connection is the one that counts"
    why: "Each bind replaces the identity of the connection (RFC 4511 §4.2.1)."
  - text: "As bob: a bind sets the connection's identity until the next bind"
    correct: true
    why: "That is why SSSD can check a user's password with a bind on a separate connection and keep its own connection as cn=sssd."
  - text: "As both: the server combines the rights of every identity bound on the connection"
    why: "There is one identity at a time; the newest bind decides."
```

```quiz
question: "Why does a careful client send StartTLS before its bind, never after?"
choices:
  - text: "slapd refuses StartTLS on a connection that has already bound"
    why: "OpenLDAP can be told to (olcDisallows tls_authc), but that isn't the main reason."
  - text: "A simple bind carries the password, so it must travel inside TLS"
    correct: true
    why: "Everything before StartTLS is in the clear. ldap-directory-protect captures a password from a bind sent before it."
  - text: "The bind would be undone by StartTLS"
    why: "The reason is what the bind carries: the password would cross the network unprotected."
```

<details class="deeper"><summary>Going deeper: what an LDAP message is made of</summary>

Every message in either direction is an `LDAPMessage` ([RFC 4511 §4.1.1](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.1.1)) with three parts:

| Part | What it holds |
|---|---|
| `messageID` | a number the client picks for each request; the server's answer carries the same number, so a client can have several requests open on one connection and match each answer to its request. 0 is kept for unsolicited notifications from the server. |
| `protocolOp` | which operation this is (bindRequest, searchResEntry, …) and its fields |
| `controls` | optional extras attached to one request, each named by an OID: the paged-results control (RFC 2696) and the Sync request control that replication uses (RFC 4533) are both controls |

Messages are encoded with the Basic Encoding Rules (BER) of Abstract Syntax Notation One (ASN.1), a
binary type-length-value format, with some restrictions ([RFC 4511 §5.1](https://www.rfc-editor.org/rfc/rfc4511.html#section-5.1)). That is why a capture shows
LDAP only after a decoder, such as Wireshark's, turns the bytes back into names.

The restrictions are that
only the definite form of length encoding is used and that octet strings are encoded in the primitive form
only; the RFC says they are meant to ease the overhead of encoding and decoding. RFC 1487 had already
chosen a lightweight BER over full X.500 encoding. The RFCs give no further reason for choosing binary
over text.

Three details that explain things you will see:

- After a bind request, a client may send nothing else until the bind's answer arrives ([RFC 4511
  §4.2.1](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.2.1)). Other operations can overlap; a bind can't.
- The server may send a **Notice of Disconnection** before it closes a connection on its own, the
  only unsolicited message in the core protocol ([RFC 4511 §4.4.1](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.4.1)).
- slapd, OpenLDAP's server program, counts the operations of each connection from 0 and logs them as `op=`. A line such as
  `conn=1061 op=0 BIND` is the first operation on connection 1061.

</details>

## Result codes: how a directory says no

Most LDAP clients are programs (SSSD, web applications, replication engines), not humans reading an
error page, so a bare "failed" would not help them. Every answer except a search entry or a search
reference carries a structured **LDAP result** ([RFC 4511 §4.1.9](https://www.rfc-editor.org/rfc/rfc4511.html#section-4.1.9)) with up to four parts. The RFC doesn't
state a design reason for the layout, but it does say the diagnostic text is not standardized and must not
be relied on, which is why a program branches on the code:

- a **result code**, a number with a name, such as `noSuchObject` (32);
- a **matched DN**: when a name wasn't found, the deepest part of it that was (subject to access controls);
- a **diagnostic message**, free text from the server, which the tools print as `additional info:`;
- for code 10 only, a **referral**: the LDAP URLs of the server to ask instead.

Notice the difference between codes 32 and 50. A 50 tells the caller the entry is there and the rules say
no. OpenLDAP's access rules have a separate disclose level, "needed for information disclosure on error"
(Administrator's Guide, "Access Control"); the lab shows that a caller without it gets 32 as if the entry
were not there. The documentation doesn't spell out the reasoning, but the effect is that a stranger can't
use the error code to learn which names exist.

The tools print the code's name and number, such as `ldap_add: No such object (32)`. RFC 4511 Appendix A
lists them all; five aren't errors at all: success (0), compareFalse (5), compareTrue (6), referral (10)
and saslBindInProgress (14). The table below pairs each code you meet in this module with the condition it
signals, so you know whether to check the network, the connection, the name, or the rules:

| Code | Name | Means | Where you meet it |
|---|---|---|---|
| 0 | success | done | every lab |
| 10 | referral | "not me: ask that server", with its URL | `ldap-directory-replication`, a write sent to the copy |
| 13 | confidentialityRequired | the operation needs a protected connection | `ldap-directory-protect`, a bind without TLS |
| 32 | noSuchObject | the entry, or a parent on the way to it, isn't there, or the client may not even know it exists | `ldap-directory-tree`, an add before its branch; `ldap-directory-protect`, an anonymous search |
| 49 | invalidCredentials | wrong DN or password at a bind | `ldap-directory-tree`, the card on how a bind is checked |
| 50 | insufficientAccessRights | the server knows you, and the access rules say no | `ldap-directory-protect`, a write as `cn=sssd` |
| 53 | unwillingToPerform | the server won't do this at all, whoever asks | a bind with a DN and an empty password (below) |
| 65 | objectClassViolation | the entry breaks its object classes' MUST and MAY lists | `ldap-reading-design`, Decision 2 |
| 66 | notAllowedOnNonLeaf | a delete of an entry that still has children | `ldap-directory-tree`, Task 4 |
| 68 | entryAlreadyExists | an add of a DN that is taken | `ldap-directory-tree`, Task 1's quiz |

Negative numbers are different: they come from the client's own library, not from the server
([ldap_error(3)](https://www.openldap.org/software/man.cgi?query=ldap_error&apropos=0&sektion=3&manpath=OpenLDAP+2.6-Release&format=html)). `Can't contact LDAP server (-1)` means no LDAP conversation started at all, and
`Connect error (-11)` at StartTLS, as in `ldap-directory-protect`, means the TLS handshake failed, so the
library gave up before the server could answer anything.

```show
title: "Five answers, five different problems"
text: "Step through five refusals captured in this module's labs, and read what each code says about where to look."
simplifies: "Each step is one command's output, trimmed to the result lines; the commands themselves are in each lab."
scene: {type: terminal, host: "root@ws1: ~", prompt: "#"}
simulate:
  - caption: "In ldap-directory-tree, the people are loaded before their branch exists. 32: something on the way to the entry is missing, so look at the parent."
    run:
      cmd: ldapadd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W -f /root/ldif/people.ldif
      out: |
        adding new entry "uid=alice,ou=people,dc=harbor,dc=test"
        ldap_add: No such object (32)
      hl: {"No such object (32)": bad}
      from: "ldap-directory-tree, OpenLDAP 2.6.10, Task 1"
  - caption: "In ldap-directory-protect, alice binds without TLS once simple_bind=128 is set. 13 is about the connection, not the password: add -ZZ."
    run:
      cmd: ldapwhoami -x -H ldap://ldap1.harbor.test -D uid=alice,ou=people,dc=harbor,dc=test -w Alice-2026
      out: |
        ldap_bind: Confidentiality required (13)
        	additional info: confidentiality required
      hl: {"Confidentiality required (13)": bad}
      from: "ldap-directory-protect, OpenLDAP 2.6.10, Task 3"
  - caption: "The service account tries to change bob's shell. 50: the server knows exactly who asked, and the rules don't allow it."
    run:
      cmd: "printf '…loginShell…' | ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=sssd,… -w Sssd-2026"
      out: |
        modifying entry "uid=bob,ou=people,dc=harbor,dc=test"
        ldap_modify: Insufficient access (50)
      hl: {"Insufficient access (50)": bad}
      from: "ldap-directory-protect, OpenLDAP 2.6.10, Task 4"
  - caption: "In ldap-directory-replication, frank sends a change to the read-only copy, ldap2. 10 isn't a failure: the answer names the server that takes writes, and the DN to change there."
    run:
      cmd: "printf '…loginShell…' | ldapmodify -x -ZZ -H ldap://ldap2.harbor.test -D uid=frank,… -w Frank-2026"
      out: |
        modifying entry "uid=frank,ou=people,dc=harbor,dc=test"
        ldap_modify: Referral (10)
        	referrals:
        		ldap://ldap1.harbor.test/uid=frank,ou=people,dc=harbor,dc=test
      hl: {"Referral (10)": warn, "ldap://ldap1.harbor.test/uid=frank,ou=people,dc=harbor,dc=test": info}
      from: "ldap-directory-replication, OpenLDAP 2.6.10, Task 3"
  - caption: "Before ws1 trusts the lab's CA, StartTLS itself fails. -11 is the client library's own code: the server never got to answer."
    run:
      cmd: ldapwhoami -ZZ -x -H ldap://ldap1.harbor.test
      out: |
        ldap_start_tls: Connect error (-11)
        	additional info: error:0A000086:SSL routines::certificate verify failed (self-signed …)
      hl: {"Connect error (-11)": bad, "certificate verify failed": bad}
      from: "ldap-directory-protect, OpenLDAP 2.6.10 with OpenSSL 3, Task 2"
  - caption: "Outcome: the number says where to look. Negative: the client or the network. 13: the connection. 32 or 50: the name or the rules. 10: another server."
```

```quiz
question: "An anonymous search for uid=bob returns No such object (32), and the same search as cn=sssd finds him. Which is the best reading?"
choices:
  - text: "bob's entry is damaged, and only some clients can see it"
    why: "One client found it with all its attributes; nothing is wrong with the entry."
  - text: "The access rules give anonymous nothing, not even disclose, so slapd answers as if the entry weren't there"
    correct: true
    why: "Without disclose, slapd won't even admit an entry exists (slapd.access(5)): 32, not 50, is what a stranger gets."
  - text: "Anonymous searches use a different base"
    why: "The base was the same; what differs is who asked."
```

```quiz
question: "A script reports ldap_sasl_bind(SIMPLE): Can't contact LDAP server (-1). Where do you look first?"
choices:
  - text: "The access rules on the server"
    why: "Access rules answer with codes such as 50 or 32. A negative code means no answer came back at all."
  - text: "The network path and whether slapd is listening on that address and port"
    correct: true
    why: "Negative codes come from the client library (ldap_error(3)); -1 means it couldn't reach the server."
  - text: "The password in the script"
    why: "A wrong password is Invalid credentials (49), an answer from a server that was reached."
```

<details class="deeper"><summary>Going deeper: the result codes by family (RFC 4511 Appendix A)</summary>

The numbers are grouped by what went wrong. The ranges are a habit of the specification rather than a
rule, but they help you read a code you haven't met:

| Range | Family | Codes |
|---|---|---|
| 0–14 | the operation's outcome, limits and protection | success (0), operationsError (1), protocolError (2), timeLimitExceeded (3), sizeLimitExceeded (4), compareFalse (5), compareTrue (6), authMethodNotSupported (7), strongerAuthRequired (8), referral (10), adminLimitExceeded (11), unavailableCriticalExtension (12), confidentialityRequired (13), saslBindInProgress (14) |
| 16–21 | attribute problems | noSuchAttribute (16), undefinedAttributeType (17), inappropriateMatching (18), constraintViolation (19), attributeOrValueExists (20), invalidAttributeSyntax (21) |
| 32–36 | name problems | noSuchObject (32), aliasProblem (33), invalidDNSyntax (34), aliasDereferencingProblem (36) |
| 48–50 | security | inappropriateAuthentication (48), invalidCredentials (49), insufficientAccessRights (50) |
| 51–54 | the service | busy (51), unavailable (52), unwillingToPerform (53), loopDetect (54) |
| 64–71 | update problems | namingViolation (64), objectClassViolation (65), notAllowedOnNonLeaf (66), notAllowedOnRDN (67), entryAlreadyExists (68), objectClassModsProhibited (69), affectsMultipleDSAs (71) |
| 80 | anything else | other (80) |

Two habits worth having: read the **matched DN** on a 32, because it tells you how far down the name
the server got; and read the **additional info** on every error, because the server often names the
exact attribute or rule there.

</details>

## Binds: who the server thinks you are

A directory serves very different callers on the same port: an anonymous client reading public
information, a Linux server checking a user's password, and root editing the server's own configuration
over a local socket.

The Bind operation has two authentication methods, simple and SASL, and the simple method has three mechanisms of its own, which gives four kinds of bind. They can leave the connection with different identities ([RFC 4513
§5](https://www.rfc-editor.org/rfc/rfc4513.html#section-5)).

Knowing which bind a client sent tells you whether a password crossed the network and what identity
the server is judging:

| Bind | The client sends | The connection is then | In this module |
|---|---|---|---|
| anonymous | no DN, no password | anonymous | `ldapsearch -x` without `-D` |
| unauthenticated | a DN and an **empty** password | anonymous, if the server allows it at all | refused by slapd (below) |
| simple | a DN and its password | that DN | `-x -D … -W`, and every SSSD password check |
| SASL | a mechanism's name and its messages | an identity the mechanism proved | `-Y EXTERNAL` on `ldapi:///`; Kerberos in `id-kerberos` |

The unauthenticated bind carries a DN with an empty password. RFC 4513 §5.1.2 says the DN is meant for
trace (for example, logging) purposes only, and it is a classic trap for programs. A
login page that binds with the user's DN and whatever password was typed would "succeed" for an empty
password if the server treated it as anonymous, and the page might let the user in without checking
anything.

RFC 4513 §5.1.2 says servers should by default refuse unauthenticated binds with
unwillingToPerform (53), and §6.3.1 warns that a server may return success to one, leaving the client
believing it authenticated. slapd does unless `olcAllows: bind_anon_dn` is set
([slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)). A careful program also refuses an empty password before it binds.

**SASL**, the Simple Authentication and Security Layer ([RFC 4422](https://www.rfc-editor.org/rfc/rfc4422.html)), is a framework that lets protocols
reuse existing authentication mechanisms and adopt new ones, so a site can plug in proof other than a
password without a new directory protocol. (RFC 4513 §5.1.3 notes that name and password authentication
isn't suitable in environments without confidentiality protection.)

On `ldap1`, root changes `cn=config` with the
**EXTERNAL** mechanism over the local socket: slapd asks the kernel which user is on the other end and
maps root to an identity, with no password at all. In `id-kerberos`, the **GSSAPI** mechanism (RFC 4752)
binds with a Kerberos ticket instead.

Because protection can come from TLS, from a SASL security layer, or from a local Unix socket, slapd
gives each connection one number, a **security strength factor** (SSF), that approximates the effective
key length of the protection (0 means none). Plain network connections get 0, TLS connections get the key
size of the cipher, and the local socket gets 71 by default (`olcLocalSSF`, [slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)).
`olcSecurity` can then require a minimum, such as `simple_bind=128` in `ldap-directory-protect`.

```show
title: "Three binds in slapd's log"
text: "Step through slapd's own log lines for three binds in ldap-directory-replication: root over the local socket, a service account over TLS, and what the numbers say."
simplifies: "The time stamps and the syslog prefix are cut, and long DNs and the cipher name are shortened with …; each line is otherwise as slapd wrote it."
scene: {type: terminal, host: "root@ldap1: ~", prompt: "#", from: "ldap-directory-replication, OpenLDAP 2.6.10 on ldap1: journalctl -u slapd after the checks"}
simulate:
  - caption: "Root changes cn=config through ldapi:///. The bind arrives with an empty DN and method=163, the tag of a SASL bind (RFC 4511 §4.2)."
    run:
      cmd: journalctl -u slapd --no-pager | grep -E "BIND dn=|ssf=" | tail -12
      out: |
        conn=1061 op=0 BIND dn="" method=163
      hl: {"method=163": info}
  - caption: "EXTERNAL proves root from the socket: the identity is built from the user and group numbers, 0 and 0. ssf=71 is the local socket's default strength."
    run:
      out: |
        conn=1061 op=0 BIND dn="gidNumber=0+uidNumber=0,cn=peercred,…" mech=EXTERNAL bind_ssf=0 ssf=71
      hl: {"mech=EXTERNAL": ok, "ssf=71": ok}
  - caption: "A check on ws1 searches as cn=sssd with -ZZ. First the TLS handshake on the new connection: 256-bit keys, so ssf=256."
    run:
      out: |
        conn=1062 fd=17 TLS established tls_ssf=256 ssf=256 tls_proto=TLSv1.3 …
      hl: {"tls_ssf=256": ok}
  - caption: "Then the simple bind, op=1 because StartTLS was op=0. slapd logs it as it arrives (method=128, a simple bind) and when it's done. bind_ssf=0: a simple bind adds no protection of its own; the connection's ssf=256 comes from TLS."
    run:
      out: |
        conn=1062 op=1 BIND dn="cn=sssd,ou=services,dc=harbor,dc=test" method=128
        conn=1062 op=1 BIND dn="cn=sssd,ou=services,dc=harbor,dc=test" mech=SIMPLE bind_ssf=0 ssf=256
      hl: {"method=128": info, "mech=SIMPLE bind_ssf=0 ssf=256": ok}
  - caption: "Outcome: every bind leaves a line with who, how and how well protected. Reading ssf= is the quickest way to prove that a client used TLS."
```

```quiz
question: "A web application checks logins by binding as the user's DN with the password typed in the form. A user submits an empty password. What should happen?"
choices:
  - text: "The bind succeeds as anonymous, and the application lets the user in"
    why: "That is the trap RFC 4513 §5.1.2 warns about: an unauthenticated bind isn't a password check."
  - text: "The application refuses the empty password itself, and slapd would refuse the bind with unwillingToPerform (53) anyway"
    correct: true
    why: "Both layers matter: slapd refuses by default unless olcAllows bind_anon_dn is set, and the application shouldn't send it."
  - text: "slapd answers Invalid credentials (49)"
    why: "An empty password isn't checked against the hash at all; slapd refuses the kind of bind (53)."
```

```quiz
question: "slapd's log shows mech=SIMPLE bind_ssf=0 ssf=0 for a bind that carried a password. What does that tell you?"
choices:
  - text: "The password crossed the network in the clear"
    correct: true
    why: "ssf=0 is a connection with no TLS. With simple_bind=128 in olcSecurity, slapd would have refused it with 13."
  - text: "The password was wrong"
    why: "The SSF says how the connection was protected, not whether the password was right."
  - text: "Nothing: bind_ssf is always 0 for simple binds, so the line is normal"
    why: "bind_ssf is 0 for every simple bind; ssf is the connection's strength, and 0 there means no TLS."
```

<details class="deeper"><summary>Going deeper: SASL mechanisms you may meet</summary>

| Mechanism | Proof | Defined in | Where it fits |
|---|---|---|---|
| EXTERNAL | something outside LDAP already proved who you are: the Unix user on `ldapi:///`, or a TLS client certificate | RFC 4422 Appendix A | root's administration of `cn=config`; certificate-based service accounts |
| GSSAPI | a Kerberos ticket | RFC 4752 | `id-kerberos` and `id-ad`: binds without a password |
| SCRAM-SHA-256 | a challenge and response from the password, which never crosses the wire | RFC 5802, RFC 7677 | the server must keep SCRAM's own stored keys for each user; an `{SSHA}` hash can't answer the challenge |
| PLAIN | a name and password, like a simple bind | RFC 4616 | only inside TLS |
| DIGEST-MD5 | a challenge and response | moved to Historic by RFC 6331 | old configurations; don't start new ones |

`supportedSASLMechanisms` in the root DSE (next section) lists what a server offers. SASL can also
protect the connection itself (a "security layer"), which is why a SASL bind can have a `bind_ssf`
above 0; with TLS around the connection, most deployments don't use that.

</details>

## Asking the server about itself: the root DSE

A new Linux server or tool pointed at a directory doesn't yet know the tree's top suffix, or which
features and SASL mechanisms the server supports.

It can ask with the ordinary Search operation on one
special entry with an **empty** DN, above every tree the server holds: the **root DSE**
(DSA-specific entry, where DSA, Directory System Agent, is the X.500 name for a directory server). It says
what the server holds and what it can do ([RFC 4512 §5.1](https://www.rfc-editor.org/rfc/rfc4512.html#section-5.1)).

A client reads it with a search whose base is
the empty DN and whose scope is `base`, naming the attributes it wants, because they are operational and
not sent unless asked for:

```bash
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -b "" -s base namingContexts supportedControl supportedExtension supportedSASLMechanisms
```

- `-b ""` is the empty base, the root DSE; `-s base` reads that one entry.
- The names after the options are the attributes asked for; `+` would ask for every operational one.

Each attribute in the root DSE answers one setup question a client has before it can do real work:

| Attribute | Tells the client | Used by |
|---|---|---|
| `namingContexts` | the suffixes this server holds, such as `dc=harbor,dc=test` | SSSD, when `ldap_search_base` isn't set (sssd-ldap(5)) |
| `supportedLDAPVersion` | the protocol versions it speaks: 3 today | every client |
| `supportedControl` | the OIDs of the controls it accepts, such as paged results | SSSD, to decide whether to page (sssd-ldap(5), `ldap_disable_paging`) |
| `supportedExtension` | the OIDs of its extended operations, such as StartTLS and Password Modify | tools that need them |
| `supportedSASLMechanisms` | the SASL mechanisms on offer | clients choosing how to bind |
| `subschemaSubentry` | where to read the schema the server knows (RFC 4512 §4.2) | schema browsers, and tools that check a class exists before they use it |

A server decides who may read its root DSE with its access rules, as for any entry. Clients need it
before they bind, so directories usually let anyone read it; if one doesn't, bind first with `-D` and
`-W`. You can try the search from `ws1` in any lab of this module from `ldap-directory-protect` on, when
the servers have TLS.

```show
title: "Above every tree: the root DSE"
text: "Step from the empty DN down to what ldap1 holds in the labs, and see which part a client finds where."
simplifies: "Only ldap1's two databases are drawn, with one branch each; the schema entry and the other operational entries are left out."
scene:
  type: tree
  layout: outline
  from: "ldap-directory-tree, OpenLDAP 2.6.10 on ldap1: the data suffix and cn=config"
  nodes:
    - {id: root, label: "\"\" (the root DSE)"}
    - {id: harbor, label: "dc=harbor,dc=test", parent: root}
    - {id: people, label: "ou=people", parent: harbor}
    - {id: config, label: "cn=config", parent: root}
    - {id: db, label: "olcDatabase={1}mdb", parent: config}
simulate:
  - caption: "A client that knows only ldap1's address reads the entry with the empty DN, scope base. It is not part of any tree, and every tree hangs below it."
    mark: {root: {text: "read first", tone: info}}
  - caption: "Its namingContexts names the data tree, dc=harbor,dc=test. SSSD with no ldap_search_base set searches from there."
    mark: {harbor: {text: namingContexts, tone: ok}}
  - caption: "slapd's own configuration is a second tree, cn=config. It is read and changed with LDAP too, by root over ldapi:///, as in every lab of this module."
    mark: {config: {text: "slapd's settings", tone: warn}}
  - caption: "Inside cn=config, olcDatabase={1}mdb is the database that holds dc=harbor,dc=test; its olcAccess, olcDbIndex and olcSuffix are there."
    mark: {db: {text: "olcSuffix: dc=harbor,…", tone: muted}}
  - caption: "Outcome: one search with an empty base tells a client what the server holds and what it supports, before it has bound or guessed anything."
```

```quiz
question: "SSSD on a new server has no ldap_search_base in sssd.conf, and the directory's root DSE lists two namingContexts. What happens?"
choices:
  - text: "SSSD searches both trees"
    why: "sssd-ldap(5) says namingContexts must have a single value for SSSD to use it."
  - text: "SSSD can't work out a search base from namingContexts, so you set ldap_search_base yourself"
    correct: true
    why: "With no defaultNamingContext, SSSD uses namingContexts only when it has one value (sssd-ldap(5)). Setting the base is clearer anyway."
  - text: "SSSD picks the first one alphabetically"
    why: "SSSD doesn't guess between several suffixes."
```

## Attributes nobody typed: operational attributes

A directory also keeps bookkeeping about every entry, such as when it was created, who last modified
it, and a permanent identifier. Look at an entry with `ldapsearch` and you see only the attributes
someone wrote.

The server keeps **operational attributes** as well, which it maintains itself and returns
only when a client names them or asks for `+` ([RFC 4512 §3.4](https://www.rfc-editor.org/rfc/rfc4512.html#section-3.4), RFC 3673). The RFC doesn't give a reason
for the split. Most can't be changed by clients at all: the schema marks them `NO-USER-MODIFICATION`
(RFC 4512 §4.1.2). Look at the job each one does when you audit an account, rename an entry, or check
whether two replicas agree:

| Attribute | Holds | Set by | You use it to |
|---|---|---|---|
| `createTimestamp`, `creatorsName` | when the entry was made, and the DN that made it | every server (RFC 4512 §3.4) | find who added an account |
| `modifyTimestamp`, `modifiersName` | the last change, and who made it | every server (RFC 4512 §3.4) | answer "who changed this, and when?" for the last change |
| `structuralObjectClass` | the entry's one structural class | every server (RFC 4512 §3.4) | see what an entry *is* |
| `entryUUID` | a unique ID that stays when the entry is renamed | servers that support RFC 4530, OpenLDAP among them | follow an entry across a ModifyDN; replication matches entries by it |
| `entryCSN` | the change sequence number of the entry's last change | OpenLDAP (slapo-syncprov(5)) | replication: which copy of a change is newer |
| `contextCSN` | on the suffix entry, the newest CSN in the whole database | OpenLDAP's syncprov overlay | compare two servers: equal means in step |
| `memberOf` | the groups that list this entry by DN | an overlay, a plug-in on an OpenLDAP database (`ldap-reading-design`, Decision 2) | ask one entry for its groups |

`modifiersName` answers "who changed this?" for the **last** change only. An audit trail of every change
needs the server to log them, which `ldap-reading-design` covers under "Running it day to day".

```show
title: "What the server keeps beside alice's attributes"
text: "Step through the operational attributes a search for + returns, and the one the replication lab compares."
simplifies: "Only names and who sets them are shown for alice, whose timestamps differ in every run; the contextCSN value is the one ldap-directory-replication printed."
scene:
  type: table
  from: "ldap-directory-replication, OpenLDAP 2.6.10: contextCSN on ldap1 and ldap2 after Task 2"
tables:
  "uid=alice, operational":
    columns: [attribute, set when, by]
    rows:
      - [createTimestamp, the add, slapd]
      - [creatorsName, the add, slapd]
      - [modifiersName, every change, slapd]
      - [entryUUID, the add, slapd]
      - [entryCSN, every change, slapd]
  "dc=harbor,dc=test":
    columns: [server, contextCSN]
    rows:
      - [ldap1, "20261225064833.855491Z#000000…"]
      - [ldap2, "20261225064833.855491Z#000000…"]
simulate:
  - caption: "When the administrator added alice in ldap-directory-tree, slapd wrote createTimestamp and creatorsName: cn=admin, the DN that was bound."
    mark: {"uid=alice, operational": {createTimestamp: info, creatorsName: info}}
  - caption: "ldappasswd set her password a moment later. That was a change, so slapd moved modifiersName, modifyTimestamp and entryCSN on."
    mark: {"uid=alice, operational": {modifiersName: warn, entryCSN: warn}}
  - caption: "entryUUID was given once, at the add, and never changes, even if her entry is renamed or moved."
    mark: {"uid=alice, operational": {entryUUID: ok}}
  - caption: "On the suffix entry, contextCSN is the newest entryCSN in the database. In ldap-directory-replication both servers printed the same value: ldap2 had every change ldap1 had."
    mark: {"dc=harbor,dc=test": {ldap1: ok, ldap2: ok}}
  - caption: "Outcome: the server records when, who and which version for every entry, without anyone writing it. Ask for + to see it."
```

```quiz
question: "An application stores each user's DN, and users are sometimes moved in the tree. Which attribute would let it find the same entry after a move?"
choices:
  - text: "modifyTimestamp"
    why: "It changes with every modification and says nothing about which entry it is."
  - text: "entryUUID"
    correct: true
    why: "It is set once and survives renames and moves (RFC 4530)."
  - text: "cn"
    why: "cn is the person's name, which can change and isn't unique."
```

```quiz
question: "ldapsearch -LLL for uid=alice with no attribute list shows no createTimestamp. Why?"
choices:
  - text: "OpenLDAP doesn't keep it"
    why: "It does; every server keeps createTimestamp (RFC 4512 §3.4)."
  - text: "Operational attributes come back only when named or with +"
    correct: true
    why: "No attribute list means all user attributes; operational ones must be asked for (ldapsearch(1), RFC 3673)."
  - text: "The access rules hide it from the administrator"
    why: "The administrator's root DN isn't limited by access rules; the attribute simply wasn't asked for."
```

## Big answers: limits and paging

The Administrator's Guide says it is usually desirable to limit the server resources that each client
can consume. So slapd puts two limits on every search: at most **500 entries** and at
most **3600 seconds**, unless the administrator sets others (`olcSizeLimit`, `olcTimeLimit`,
[slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html)).

The consequence when a search hits the size limit is subtle: slapd sends the entries up
to the limit and then an error saying the limit was hit (OpenLDAP Administrator's Guide, "Limits"). A
program that ignores the result code silently believes the directory has only 500 people.

There are two ways around the ceiling, each for a different job. For a trusted bulk reader like
replication, the administrator lifts the limit for that one identity with `olcLimits`, as
`ldap-directory-replication` does for the replication account, which must read everything.

For clients that want the results in
chunks, the **paged results control** ([RFC 2696](https://www.rfc-editor.org/rfc/rfc2696.html), meant for clients with limited resources) asks for a page of so many entries, and the server answers each page with an opaque cookie the
client sends back to resume where it left off. `ldapsearch -E
pr=200/noprompt` pages by 200 (ldapsearch(1)). Paging doesn't escape the server's ceiling by itself: by default the hard size limit
still applies to the total across pages (Administrator's Guide, "Limits").

SSSD pages its searches, 1000 entries a page unless `ldap_page_size` is set, when the root DSE lists
the paging control ([sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)). Mostly it doesn't need to: it looks up one user or group at a time,
and listing every user (`enumerate`) is off by default because it downloads the whole directory
(sssd.conf(5)).

```show
title: "Who limits a search, and by how much"
text: "Step through the limits between SSSD's question and slapd's answer, with the defaults their manuals give."
simplifies: "Default values only; the labs keep them except where the last row says so."
scene:
  type: table
  from: "ldap-directory-sssd and -replication: OpenLDAP 2.6.10 and SSSD 2.10.1 defaults"
tables:
  "search limits":
    columns: [setting, where, default]
    rows:
      - [olcSizeLimit, slapd, "500 entries"]
      - [olcTimeLimit, slapd, "3600 s"]
      - [ldap_page_size, SSSD, "1000 per page"]
      - [ldap_search_timeout, SSSD, "6 s"]
      - [enumerate, SSSD, "false"]
      - [olcLimits, replication lab, "unlimited for cn=replicator"]
simulate:
  - caption: "slapd's own limits: a search gets at most 500 entries and 3600 seconds unless the administrator sets others (slapd-config(5))."
    mark: {"search limits": {olcSizeLimit: warn, olcTimeLimit: warn}}
  - caption: "SSSD asks for pages of 1000 when the server offers paging, and gives up on a search after 6 seconds, answering from its cache and going offline (sssd-ldap(5))."
    mark: {"search limits": {ldap_page_size: info, ldap_search_timeout: info}}
  - caption: "SSSD doesn't list the whole directory unless enumerate is on; it asks for one user or group at a time (sssd.conf(5))."
    mark: {"search limits": {enumerate: ok}}
  - caption: "The replication account must read every entry, so ldap-directory-replication lifts the size and time limits for that one DN with olcLimits."
    mark: {"search limits": {olcLimits: ok}}
  - caption: "Outcome: the server sets the ceiling, the client chooses the page size, and the administrator raises the ceiling only for the identities that need it."
```

```quiz
question: "A nightly report script lists every person and always counts exactly 500, though Harbor grows. What is going on?"
choices:
  - text: "The directory holds exactly 500 people"
    why: "A count that never moves while people join is the limit, not the data."
  - text: "The search hits slapd's default size limit; the script ignores the error and counts what came back"
    correct: true
    why: "slapd sends the entries up to the limit and an error. Page the search, or lift the limit for the report's account with olcLimits, and check the result code."
  - text: "SSSD's page size cuts the answer"
    why: "The script talks to slapd directly; SSSD's settings play no part, and its page size is 1000 anyway."
```

## What this module adds

`users-reading-directory` showed the client side: a Linux server that reads accounts from somewhere.
Nobody in that lesson ran the "somewhere". This module does: you run an OpenLDAP directory server,
`slapd`, on the lab node `ldap1`, and the Linux servers `srv1` and `srv2` use it.

```mermaid
flowchart TD
  P["ldap-primer<br/>(this lesson)"] --> R["ldap-reading-design<br/>trees, filters, scopes, access rules"]
  R --> T["ldap-directory-tree<br/>build the tree from LDIF, search it"]
  T --> X["ldap-directory-protect<br/>TLS, no anonymous reads, a service account"]
  X --> S["ldap-directory-sssd<br/>srv1 and srv2 sign people in"]
  S --> U["ldap-directory-sudo<br/>sudo rules from the directory"]
  U --> A["ldap-directory-accounts<br/>password policy, lockout, switching a leaver off"]
  A --> Y["ldap-directory-replication<br/>a second server, ldap2"]
  Y --> Z["ldap-troubleshooting<br/>tickets"]
```

The labs share one topology: two directory servers, two Linux servers that use them, and the
administrator's workstation `ws1`, all on one LAN behind a switch. Each lab starts where the one before
left off.

| Lab | What you do |
|---|---|
| `ldap-directory-tree` | load the company's people and groups from LDAP Data Interchange Format (LDIF) files, search them, remove a leaver |
| `ldap-directory-protect` | capture a password crossing the LAN, then turn on TLS, refuse unencrypted binds and close the directory to anonymous readers |
| `ldap-directory-sssd` | sign in to srv1 as a directory user; let only one group into srv2; sign in while the directory is down |
| `ldap-directory-sudo` | write sudo rules once in the directory and see both servers obey them |
| `ldap-directory-accounts` | give accounts a password policy and a lockout, and switch a leaver off without deleting the entry |
| `ldap-directory-replication` | make ldap2 a copy of ldap1 that keeps itself up to date, and keep logins working when ldap1 stops |

```show
title: "Six labs, one office"
text: "Step through the series: each lab adds one thing to the same five nodes, and the next lab starts from there."
simplifies: "One item per lab on the node it changes most; each lab's tasks are in the lab itself."
scene:
  type: lanes
  from: "the module's lab list: labs/id-ldap (module.yaml, directory/series.yaml)"
  lanes: [ldap1, ldap2, {srvs: "srv1, srv2"}, ws1]
  slots: [{tree: tree}, {protect: protect}, {sssd: sssd}, {sudo: sudo}, {acc: accounts}, {repl: replication}]
  items:
    - {id: t1, lane: ws1, at: tree, text: "LDIF in, searches", hidden: true}
    - {id: t2, lane: ldap1, at: tree, text: "people, groups", hidden: true}
    - {id: p1, lane: ldap1, at: protect, text: "TLS, access rules", hidden: true}
    - {id: s1, lane: srvs, at: sssd, text: "SSSD logins", hidden: true}
    - {id: u1, lane: ldap1, at: sudo, text: "sudo schema, rules", hidden: true}
    - {id: u2, lane: srvs, at: sudo, text: "sudo from SSSD", hidden: true}
    - {id: a1, lane: ldap1, at: acc, text: "password policy", hidden: true}
    - {id: a2, lane: srvs, at: acc, text: "locked: refused", hidden: true}
    - {id: r1, lane: ldap2, at: repl, text: "a read-only copy", hidden: true}
    - {id: r2, lane: srvs, at: repl, text: "fail over to ldap2", hidden: true}
simulate:
  - caption: "ldap-directory-tree: from ws1 you load HR's LDIF files into ldap1, search them and remove a leaver. Everything still crosses the LAN in the clear."
    pins: {now: tree}
    add: [t1, t2]
  - caption: "ldap-directory-protect: you capture a password on the wire, then give ldap1 TLS, refuse binds without it, and close the directory to anonymous readers."
    pins: {now: protect}
    add: [p1]
  - caption: "ldap-directory-sssd: srv1 and srv2 sign directory users in through SSSD, srv2 only lets ops in, and srv1 keeps working while ldap1 is unreachable."
    pins: {now: sssd}
    add: [s1]
  - caption: "ldap-directory-sudo: sudo rules move into the directory, and both servers obey the same rules."
    pins: {now: sudo}
    add: [u1, u2]
  - caption: "ldap-directory-accounts: ldap1 gets a password policy that locks an account after three wrong passwords, and dave's account is switched off without deleting his entry."
    pins: {now: acc}
    add: [a1, a2]
  - caption: "ldap-directory-replication: ldap2 becomes a copy that keeps itself up to date, and the servers carry on when ldap1 stops."
    pins: {now: repl}
    add: [r1, r2]
```

```quiz
question: "Why does ldap-directory-protect come before ldap-directory-sssd, not after?"
choices:
  - text: "SSSD can't read a directory that has access rules"
    why: "SSSD reads it fine with its own account; the rules are what make that account necessary."
  - text: "SSSD sends people's passwords to the directory at every login, so the connection must be protected first"
    correct: true
    why: "Every SSSD password check is a bind that carries the password. ldap-directory-protect shows one in a capture before TLS is on."
  - text: "TLS is needed for replication, which SSSD uses"
    why: "Replication comes last; SSSD needs TLS for its own binds."
```

## Where the big products fit

OpenLDAP is one of several directory servers, and the protocols you learn here are the same in all of
them. You will meet these in practice:

| Product | What it is | In this area |
|---|---|---|
| OpenLDAP | an open-source LDAP server; the labs run its `slapd` | this module |
| 389 Directory Server | the open-source LDAP server behind FreeIPA and Red Hat Identity Management | named here only |
| FreeIPA | an open-source identity system built from 389 Directory Server, MIT Kerberos, a certificate authority and SSSD, managed as one, with a web interface | named here and in `ad-primer` |
| Active Directory | Microsoft's directory for Windows domains: LDAP, Kerberos and DNS together | `id-ad`, with Samba's open-source AD domain controller |
| Keycloak | an open-source identity provider for OpenID Connect and SAML | `id-sso` |

This area runs open-source software only, so Windows itself isn't in the labs: the Active Directory labs
use Samba, which speaks the same protocols, and Linux servers as the domain's members. What carries over
between products is the protocol: binds, searches, filters, result codes and the root DSE behave as in
this lesson everywhere. What changes is the schema and the tools: Active Directory names a person's login
`sAMAccountName` rather than `uid`, and keeps `memberOf` on every entry itself (Microsoft Learn).

```show
title: "Same protocol, different servers"
text: "Step through what you learn in this module and where it carries over."
simplifies: "One row per idea; each product's own tools and schema are left to its module."
scene:
  type: table
  from: "this area's modules: id-ldap (OpenLDAP 2.6.10), id-ad (Samba AD), id-sso (Keycloak)"
tables:
  "what carries over":
    columns: [idea, "OpenLDAP (here)", "Samba AD (id-ad)"]
    rows:
      - [binds and result codes, "this lesson", "the same"]
      - [filters and scopes, ldap-reading-design, "the same"]
      - [root DSE, "this lesson", "the same idea"]
      - [login name attribute, uid, sAMAccountName]
      - [groups of a user, "memberUid, or an overlay", "memberOf, kept by AD"]
simulate:
  - caption: "The protocol is the standard: a bind, a search and their result codes are RFC 4511 everywhere, so ldapsearch works against Samba AD too."
    mark: {"what carries over": {"binds and result codes": ok, "filters and scopes": ok}}
  - caption: "Every server has a root DSE; Active Directory fills it with its own extra attributes, so a client can discover a domain the same way."
    mark: {"what carries over": {"root DSE": ok}}
  - caption: "The schema differs: the attribute a login name lives in, and how a user's groups are found. Filters that name attributes must be rewritten."
    mark: {"what carries over": {"login name attribute": warn, "groups of a user": warn}}
  - caption: "Outcome: learn the protocol once; learn each product's schema and tools in its own module."
```

```quiz
question: "A script searches OpenLDAP with (uid=alice). Pointed at Samba AD, it finds nothing. Which part of the script must change?"
choices:
  - text: "The protocol: AD doesn't speak LDAP searches"
    why: "AD answers LDAP searches; ldapsearch works against it."
  - text: "The filter's attribute: AD keeps the login name in sAMAccountName"
    correct: true
    why: "The protocol is the same; the schema differs, and a filter names schema attributes."
  - text: "The scope: AD only allows one-level searches"
    why: "Scopes work the same; the attribute name is what differs."
```

## Summary

- Every sign-in answers two questions in order: who are you (authentication), and what may you do (authorization).
- One account per person, kept in one directory and used by every system, means a leaver's access is ended in one place instead of on every server, application and router.
- A server asks the directory through SSSD, a web application trusts an identity provider's signed message, and a router asks an AAA server; all three roads end at the same account.
- "Disabled in the directory" doesn't yet mean "no access anywhere": SSSD's cache, Kerberos tickets and web sessions each have a lifetime, and the longest one decides how long a leaver can still get in.
- LDAP is a request-and-answer conversation over one TCP connection that remembers who is signed in on it; a careful client sends StartTLS first, then the bind, then the work.
- Read the result code before you look for a fault: 49 is a wrong name or password, 50 is a rule that says no, 32 is an entry that isn't there or that you may not know about, and a negative number comes from the client's own library.
- The root DSE tells a client what a server holds and supports, and operational attributes tell you who made or last changed an entry; both come back only when they are asked for.
- slapd stops a search at 500 entries by default and says so in the result code, so a program that ignores the code silently works with part of the directory.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Authentication | checking a proof that you are the person you say you are | Concepts for this lesson |
| Authorization | deciding what you may do, now that the system knows who you are | Concepts for this lesson |
| Directory | a database of people, groups and computers, organized as a tree and read with LDAP | Concepts for this lesson |
| Realm | the set of people and services that one Kerberos server vouches for | Concepts for this lesson |
| Identity provider (IdP) | a service that signs people in for web applications and tells each one who they are | Concepts for this lesson |
| AAA server | the server a router or switch asks whether a login or a network connection may go ahead | Concepts for this lesson |
| Single sign-on (SSO) | signing in once at the identity provider to use every application that trusts it | Three sign-ins, one account |
| Joiner-mover-leaver | the process of giving, changing and removing access as people arrive, change roles and leave | One place to change, and why it still takes time |
| Bind | the operation that changes who the server thinks is on the other end of the connection | LDAP: one conversation, many operations |
| Result code | the number and name in a server's answer that say how the operation ended | Result codes: how a directory says no |
| Security strength factor (SSF) | one number for how strongly a connection is protected, close to the key length; 0 means not at all | Binds: who the server thinks you are |
| Root DSE | the entry with an empty DN that says what a server holds and what it can do | Asking the server about itself: the root DSE |

## Check your understanding

1. srv1 lets Alice sign in and then lets her read the finance folder. Which of those steps is
   authentication and which is authorization?

   <details class="deeper"><summary>Answer</summary>

   Checking her password is authentication (who she is). Letting her read the folder, because of her
   groups, is authorization (what she may do).

   </details>

2. The wiki never sees Alice's password. How does it know who she is?

   <details class="deeper"><summary>Answer</summary>

   The identity provider checks the password and sends the wiki a signed message naming her. The wiki
   trusts the message because it trusts the identity provider's signature.

   </details>

3. Dave's account was disabled in the directory an hour ago, yet he still signed in to one server. Name one
   reason that can happen even though nothing is misconfigured.

   <details class="deeper"><summary>Answer</summary>

   A cache: the server may be unable to reach the directory and check his password against the hash
   SSSD kept at his last login, or he still has a valid Kerberos ticket or web session. Each lasts until
   its lifetime ends or someone clears it.

   </details>

4. A tool prints `Insufficient access (50)` for one change and `No such object (32)` for another, both
   made with the same account. What does each tell you about where to look?

   <details class="deeper"><summary>Answer</summary>

   50: the server found the entry and knows who you are, and an access rule refused the change, so read
   the rules for that attribute. 32: the entry, or something on the way to it, isn't there, or the
   account may not even know it exists; read the matched DN, then check the name and the rules'
   `disclose`.

   </details>

5. Which part of the map would you change so that the ops group, and only the ops group, may log in to every
   router?

   <details class="deeper"><summary>Answer</summary>

   The ops group in the directory, and the AAA server's rule that turns that group into a router role. The
   routers themselves don't change: they ask the AAA server.

   </details>

## Where you'll see this

Every lab of this area. In this module: `ldap-directory-tree` (the directory itself, its result codes),
`ldap-directory-protect` (StartTLS, binds and the SSF), `ldap-directory-sssd` (a server asking it, and
the cache), `ldap-directory-sudo` (authorization from groups), `ldap-directory-replication` (`contextCSN`,
referrals and limits), `ldap-troubleshooting`.

## Reference

- [RFC 1487](https://www.rfc-editor.org/rfc/rfc1487.html): the original 1993 Lightweight Directory Access
  Protocol specification (Yeong, Howes, Kille), bypassing much of the OSI overhead of X.500 DAP
- [Timothy A. Howes, The Lightweight Directory Access Protocol: X.500 Lite, CITI Technical Report 95-8, University of Michigan, July 27, 1995](https://www.openldap.org/pub/umich/ldap.pdf):
  what made DAP hard to run (§1), the Michigan implementation's goals and the ldapd server (§5), and the
  National Science Foundation support (§9)
- [Kurt D. Zeilenga, OpenLDAP: Five years in the making, keynote, OpenLDAP Developers' Day, San Francisco, 2003](https://mail.openldap.org/conf/odd-sfo-2003/kurt-keynote.pdf):
  U-Mich LDAP 3.3 (April 1996), NetBoolean, and the founding of the OpenLDAP Project and OpenLDAP 1.0 (August 1998)
- [389 Directory Server, History](https://www.port389.org/docs/389ds/FAQ/history.html): Netscape in 1996,
  Red Hat's acquisition (December 2004), Fedora Directory Server 1.0 (12/1/2005) and the first 389-branded
  release (1.2.1, August 17, 2009)
- [RFC 4510](https://www.rfc-editor.org/rfc/rfc4510.html): LDAPv3 Technical Specification Road Map
- [RFC 4511](https://www.rfc-editor.org/rfc/rfc4511.html): LDAP, the directory's protocol: the message
  (§4.1.1), the result (§4.1.9), bind and outstanding operations (§4.2, §4.2.1), the operations
  (§4.2–4.12), extended operations (§4.12), StartTLS (§4.14), definite-length BER encoding (§5.1), the result codes (Appendix A)
- [RFC 4512](https://www.rfc-editor.org/rfc/rfc4512.html): operational attributes (§3.4),
  `NO-USER-MODIFICATION` (§4.1.2), the subschema (§4.2), the root DSE (§5.1)
- [RFC 4513](https://www.rfc-editor.org/rfc/rfc4513.html): anonymous, unauthenticated, simple and SASL
  binds (§5, §5.1.2, §5.1.3), the unauthenticated bind risk (§6.3.1)
- [OpenLDAP Software 2.6 Administrator's Guide, Access Control](https://www.openldap.org/doc/admin26/access-control.html):
  the disclose level
- [RFC 4422](https://www.rfc-editor.org/rfc/rfc4422.html): SASL and the EXTERNAL mechanism (Appendix A);
  [RFC 4752](https://www.rfc-editor.org/rfc/rfc4752.html): GSSAPI; [RFC 5802](https://www.rfc-editor.org/rfc/rfc5802.html)
  and [RFC 7677](https://www.rfc-editor.org/rfc/rfc7677.html): SCRAM; [RFC 4616](https://www.rfc-editor.org/rfc/rfc4616.html):
  PLAIN; [RFC 6331](https://www.rfc-editor.org/rfc/rfc6331.html): DIGEST-MD5 moved to Historic
- [RFC 2696](https://www.rfc-editor.org/rfc/rfc2696.html): the paged results control;
  [RFC 3673](https://www.rfc-editor.org/rfc/rfc3673.html): `+` for all operational attributes;
  [RFC 4530](https://www.rfc-editor.org/rfc/rfc4530.html): `entryUUID`; [RFC 3062](https://www.rfc-editor.org/rfc/rfc3062.html):
  Password Modify; [RFC 4532](https://www.rfc-editor.org/rfc/rfc4532.html): "Who am I?";
  [RFC 4533](https://www.rfc-editor.org/rfc/rfc4533.html): the Sync operation
- [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120.html): Kerberos V5, realms and tickets
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html): the ID token, relying
  parties and identity providers
- [SAML 2.0 Technical Overview](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html):
  assertions, identity providers and service providers
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865.html) and [RFC 8907](https://www.rfc-editor.org/rfc/rfc8907.html):
  RADIUS and TACACS+, the AAA servers' protocols
- [IANA service names and port numbers: ldap (389), ldaps (636)](https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.xhtml?search=ldap)
- [slapd-config(5)](https://www.openldap.org/software/man.cgi?query=slapd-config&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html):
  `olcSizeLimit` (500), `olcTimeLimit` (3600), `olcLocalSSF` (71), `olcSecurity`, `olcAllows`, `olcLimits`
- [OpenLDAP Software 2.6 Administrator's Guide, Limits](https://www.openldap.org/doc/admin26/limits.html):
  what a search over the limit returns, and limits on paged searches
- [ldapsearch(1)](https://www.openldap.org/software/man.cgi?query=ldapsearch&apropos=0&sektion=1&manpath=OpenLDAP+2.6-Release&format=html):
  `-E pr=`, `-z`, `*` and `+`; [ldap_error(3)](https://www.openldap.org/software/man.cgi?query=ldap_error&apropos=0&sektion=3&manpath=OpenLDAP+2.6-Release&format=html):
  the library's negative codes
- [slapo-syncprov(5)](https://www.openldap.org/software/man.cgi?query=slapo-syncprov&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release):
  `entryCSN` and `contextCSN`; [slapd.access(5)](https://www.openldap.org/software/man.cgi?query=slapd.access&apropos=0&sektion=5&manpath=OpenLDAP+2.6-Release&format=html):
  the `disclose` level
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): `entry_cache_timeout`,
  `cached_auth_timeout`, `offline_credentials_expiration`, `offline_failed_login_attempts`, `enumerate`;
  [sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html): `ldap_search_base`,
  `ldap_page_size`, `ldap_disable_paging`, `ldap_search_timeout`, the sudo refresh intervals;
  [sss_cache(8)](https://manpages.debian.org/trixie/sssd-tools/sss_cache.8.en.html)
- [MIT Kerberos krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `ticket_lifetime`, one day by default
- [SSSD documentation](https://sssd.io/docs/introduction.html): SSSD's role and its cache; the directory servers it is the client of, and Active Directory's LDAP server (Introduction)
- [sAMAccountName](https://learn.microsoft.com/en-us/windows/win32/adschema/a-samaccountname) and
  [memberOf](https://learn.microsoft.com/en-us/windows/win32/adschema/a-memberof) (Microsoft Learn):
  Active Directory's login name and group attributes
- [FreeIPA, About](https://www.freeipa.org/page/About): FreeIPA, also Red Hat IdM, keeps all its data in
  389 Directory Server, a multi-master LDAPv3 directory (Introduction)
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  user federation, LDAP and Active Directory (Introduction)
- [OpenLDAP](https://www.openldap.org/), [389 Directory Server](https://www.port389.org/),
  [FreeIPA](https://www.freeipa.org/page/About), [Samba AD DC](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller)
  and [Keycloak](https://www.keycloak.org/): the products named
