# Accounts from a directory: LDAP and SSSD

## Introduction

**What it is, and the problem it solves.** The labs so far kept every account in local files on a single server. That breaks down in an office with forty servers and two hundred people. When someone joins, they need an account on twenty machines. When someone leaves, their access must disappear from every machine the same afternoon. A central **directory** keeps each account once, and every server asks it. This reading explains how a Linux server does that: where it looks, the protocol it speaks to the directory, the helper service in between and the login checks.

**Where it came from.** Central directories are older than the Lightweight Directory Access Protocol (LDAP). In the early 1990s the standard for them was **X.500**, and its clients spoke the **Directory Access Protocol (DAP)**. DAP was built for big systems: it ran on top of extra session and presentation layers of protocol, and needed real resources on every client that used it. That was a poor fit for the people who wanted a directory most, users at ordinary desktop computers who only wanted to look up a name. Earlier efforts to bridge that gap were each tied to one particular product.

In July 1993, W. Yeong, T. Howes and S. Kille published Request for Comments (RFC) 1487, the first LDAP. Their decision was to **keep the X.500 directory, but strip down the way a client talks to it**. LDAP's messages travel directly over the Transmission Control Protocol (TCP), skipping most of the session and presentation overhead. Names, such as an entry's distinguished name, travel as ordinary strings, and every message uses a lightweight form of the Basic Encoding Rules (BER). The RFC aimed it at simple browsers and management tools, as a complement to DAP rather than a replacement.

The lightweight protocol outgrew its first job. Directory servers such as OpenLDAP and 389 Directory Server, both named in this lesson, speak LDAP itself (today RFC 4511), and a Linux host's directory lookups are LDAP searches like the ones in Step 2.

Luke Howard, an independent consultant, published RFC 2307 in March 1998 as an Experimental RFC, to "assist the deployment of LDAP as an organizational nameservice" by mapping Unix entities such as users and groups into directory entries ([RFC 2307, Abstract](https://www.rfc-editor.org/rfc/rfc2307.html)).

**Where it's used today.** The section "Where the big products fit" names the directory products you will meet in practice, from OpenLDAP to Microsoft's Active Directory; on the Linux host their client side looks the same.

**Where this lesson fits.** This reading follows the series `users-accounts` and `users-permissions`, which kept every account in local files. The reading `users-reading-pam` goes deeper into the login checks of Step 4, and `users-troubleshooting` follows. The Identity area runs directory servers yourself, starting with `ldap-primer`.

## Before you start

- **The account files**: the fields of a line in the account file and the group file, and user and group numbers. The module's primer and its labs on accounts teach these.
- **Passwords**: a server stores a hash, a one-way scrambled form of a password, and account expiry is a separate check (the passwords lab).
- **Networking basics**: a client connects to a port on a server over the Transmission Control Protocol (TCP).

You don't need to know anything about directories. This is a reading, with nothing to run.

## The four pieces

To solve this, organizations keep accounts in one central **directory**. On a Linux server, four pieces work together to use it:

- **A lookup router** tells programs whether to check local files, the directory, or both.
- **A directory protocol**, the Lightweight Directory Access Protocol (LDAP), lets servers search the directory and verify passwords.
- **A local helper service** sits in the middle, talks to the directory and caches answers for speed and offline use.
- **A login gatekeeper** decides whether to allow each login and what to set up when it succeeds.

This lesson walks through each piece in order.

## The problem with accounts in files

Picture an office where every server keeps its own `/etc/passwd`. As the number of servers grows, three things go wrong:

- **Joining and leaving.** A new colleague needs the same account created on every server. When they leave, someone must remove it from every server. The one machine someone forgets becomes an open back door.
- **Numbers drift.** Alice might get **user identifier (UID)** 1004 on one server and 1007 on another because accounts were added in a different order. Files store numbers, not names (see the primer `users-primer`). Copy a file between those servers, or share a network drive, and it suddenly belongs to the wrong person.
- **Passwords multiply.** Each server holds its own copy of every password. Each copy is changed separately, ages separately and can leak separately.

A **directory** solves all three problems. It stores each account once — with one UID, one password and one list of groups — and every server asks it. Joining or leaving happens in one place, and every server agrees on the numbers.

## Step 1: the Name Service Switch decides where to look

Programs never read `/etc/passwd` directly. Instead, they call the standard system library (the C library) to ask questions like "who is user 1004?" or "what is alice's home folder?".

Where the library looks is controlled by the **Name Service Switch (NSS)**, configured in `/etc/nsswitch.conf` (nsswitch.conf(5)). The file has one line per kind of database, listing the sources to check in order. On the lab servers, it reads:

```text
passwd:         files
group:          files
shadow:         files
```

Here, `files` means the local files under `/etc`. A server joined to a directory adds a second source — usually `sss`, for the **System Security Services Daemon (SSSD)**, which we will cover in Step 3:

```text
passwd:         files sss
group:          files sss
```

Now every lookup checks the local files first. If the name is not there, it asks SSSD.

**Why a switch.** The C library once searched its sources in a fixed order; the switch replaced that with a list the administrator writes (see the fold below). In this lesson's own reasoning, what it buys is that no program has to know where accounts live, and what it costs is that the order on one line now decides which account wins, as the next paragraph shows.

<details class="deeper"><summary>Going deeper: from fixed lookups to the Name Service Switch</summary>

The GNU C Library manual tells the history in two lines. Lookups once relied only on files such as the account file, and other name services were later "hacked into the C library, usually with a fixed search order". The switch replaced that with a list the administrator writes, a design the manual says was modeled on the method Sun Microsystems used in the C library of Solaris 2 ([GNU C Library manual, Name Service Switch](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html)).

</details>

The order matters: a local account with the same name as a directory account hides the directory one. That is helpful for `root` and system accounts, which should always come from local files. It is dangerous, however, if someone creates a local `alice` on one server by mistake.

The `getent` tool queries accounts the exact same way normal programs do (getent(1)). That makes it the right tool whenever you want to ask "does this host know this user?". Reading `/etc/passwd` shows only the first source (`files`), while `getent` follows `/etc/nsswitch.conf` and shows what every program on the host actually sees, wherever the account came from:

```console
getent passwd alice
```

- `getent`: asks the C library's Name Service Switch for an entry, instead of reading a file directly.
- `passwd`: the database to query, matching the `passwd:` line in `/etc/nsswitch.conf`.
- `alice`: the username to look up.

You run `getent passwd` in `users-accounts-passwd-shadow` and `users-troubleshooting`.

```show
title: "getent asks the sources in order"
text: "Step through getent passwd alice and getent passwd nosuchuser on srv1: one name the first source knows, and one no source knows."
simplifies: "srv1 lists only files for passwd. On a host joined to a directory the line reads files sss, and a name files doesn't know goes on to SSSD; that host isn't drawn."
scene:
  type: lanes
  lanes: [{alice: alice}, {ghost: nosuchuser}]
  slots: [{conf: "where to look (nsswitch)"}, {files: "1. local files"}, {next: "next source"}, {result: "answer (getent)"}]
  from: "users-accounts-passwd-shadow srv1 (Debian 13), getent and /etc/nsswitch.conf, Dec 19 run"
simulate:
  - caption: "Both lookups start the same way: the system's lookup code (the C library) reads its list of where to look, the passwd line of /etc/nsswitch.conf. On srv1 it names one source: files, the local account files."
    pins: {now: conf}
    mark: {alice.conf: {text: files, tone: info}, ghost.conf: {text: files, tone: info}}
  - caption: "The local files source here means /etc/passwd. It has a line for alice, so the search stops at the first answer. It has none for nosuchuser."
    pins: {now: files}
    mark: {alice.files: {text: "found: user 1000 (UID)", tone: ok}, ghost.files: {text: not found, tone: warn}}
  - caption: "For alice no other source is asked. For nosuchuser the library would try the next source on the line, but srv1's line has no more."
    pins: {now: next}
    mark: {alice.next: {text: not asked, tone: muted}, ghost.next: {text: none listed, tone: muted}}
  - caption: "getent prints alice's line and exits 0. For nosuchuser it prints nothing and exits 2: no source knows the name."
    pins: {now: result}
    mark: {alice.result: {text: "alice:x:1000:1000:…", tone: ok}, ghost.result: {text: "not found (exit 2)", tone: bad}}
```

```mermaid
flowchart LR
  P[ls, id, login, sshd] -->|who is alice?| L[C library]
  L --> N{/etc/nsswitch.conf<br/>passwd: files sss}
  N -->|1. files| F[/etc/passwd]
  N -->|2. sss| S[SSSD]
  S --> C[(SSSD cache)]
  S -->|LDAP over TLS| D[(directory server)]
```

```quiz
question: "/etc/nsswitch.conf says passwd: files sss. A user exists both in /etc/passwd and in the directory. Which entry does getent passwd return?"
choices:
  - text: "The one in /etc/passwd, because files is asked first"
    correct: true
    why: "NSS tries the sources in the order listed and stops at the first that answers."
  - text: "The directory's, because central accounts win"
    why: "NSS has no idea of central or local; only the order in the line matters."
  - text: "Both, merged"
    why: "NSS returns the first answer; it doesn't merge entries for one name."
```

## Step 2: LDAP, the language of the directory

### Entries in a tree

Hosts talk to a directory server using the **Lightweight Directory Access Protocol (LDAP)**, defined in Request for Comments (RFC) 4511. It began in 1993 as a lighter way for small clients to reach the directories of the time, which is where the word "lightweight" comes from (see Introduction). The card steps through the change.

```show
title: "From DAP to LDAP"
text: "Step through what a client had to speak to reach the directory, before and after RFC 1487."
simplifies: "Only the differences the RFC 1487 abstract names; X.500's data model, which LDAP kept, and the later LDAP versions are left out."
stage:
  nodes:
    desk: {at: [40, 230], kind: host, label: a desktop client}
    layers: {at: [280, 30], kind: gateway, label: session + presentation}
    dir: {at: [520, 230], kind: server, label: the X.500 directory}
  links: [{desk-layers: DAP}, layers-dir, {desk-dir: TCP}]
start:
  links: {desk:dir: down}
tables:
  "talking to the directory":
    columns: [protocol, carried over, names sent as, written for]
    rows: []
simulate:
  - caption: "Early 1990s: X.500 clients speak DAP, with its session and presentation layers on every client. Heavy for a desktop that only wants to look up a name (RFC 1487, Introduction)."
    send: [{path: [desk, layers, dir], label: "DAP, full BER"}]
    ports: {desk:layers: {text: heavy client, tone: warn}}
    tables: {"talking to the directory": {set: [[DAP (X.500), session + presentation layers, full BER, the full directory service]]}}
  - caption: "July 1993, RFC 1487: LDAP runs directly over TCP and sends names as plain strings, with a lightweight form of BER."
    links: {desk:dir: up}
    send: [{from: desk, to: dir, label: "LDAP: names as text", color: "#2b8a3e"}]
    ports: {desk:dir: {text: lightweight BER, tone: ok}}
    tables: {"talking to the directory": {set: [[LDAP (RFC 1487), TCP directly, plain strings, simple browsers and tools]]}}
  - caption: "In the end the lightweight protocol became the directory protocol: directory servers speak LDAP (RFC 4511) themselves, and so does every lookup in this lesson."
    send: [{from: desk, to: dir, label: an LDAP search, color: "#2b8a3e"}]
    ports: {dir:desk: {text: speaks LDAP, tone: ok}}
    tables: {"talking to the directory": {set: [[LDAP today (RFC 4511), TCP (with TLS), plain strings, every Linux host here]]}}
```

The directory itself is organized as a tree of **entries**. Each entry has a unique path called its **distinguished name (DN)** (RFC 4512). A DN reads from the specific entry up to the top of the tree, much like a postal address written from the house number out to the country:

```text
uid=alice,ou=people,dc=office,dc=example
```

Read it from right to left: the organization `office.example` (each `dc` is a domain component), its organizational unit (`ou`) named `people`, and inside it the entry whose `uid` is `alice`.

### What an account looks like in LDAP

Each entry holds a set of **attributes** — a name paired with one or more values. Its `objectClass` values act like a form template: they declare which attributes the entry must have and which optional ones it may include.

For Unix accounts, the classic **schema** (the agreed set of entry types and attributes) comes from RFC 2307, which maps Unix entities such as users and groups into directory entries. Its two main types are `posixAccount` and `posixGroup`. They mirror the fields of `/etc/passwd` and `/etc/group` one for one.

Directory entries are often written in the **LDAP Data Interchange Format (LDIF)**, a plain text format with one attribute per line (RFC 2849). Here `cn` is the common name and `sn` is the surname (RFC 4519):

```text
dn: uid=alice,ou=people,dc=office,dc=example
objectClass: inetOrgPerson
objectClass: posixAccount
uid: alice
cn: Alice Ng
sn: Ng
uidNumber: 1004
gidNumber: 1004
homeDirectory: /home/alice
loginShell: /bin/bash

dn: cn=finance,ou=groups,dc=office,dc=example
objectClass: posixGroup
cn: finance
gidNumber: 2001
memberUid: alice
memberUid: carol
```

Compare the first entry with alice's line in `/etc/passwd` from lab `users-accounts-passwd-shadow`: username, UID, **group identifier (GID)**, full name, home folder and login shell. The second entry mirrors `/etc/group`: the `finance` group with GID `2001` and members `alice` and `carol` (`memberUid`).

Notice that no password appears here. The directory keeps its own password hash, and a host never reads it. Instead, the host asks the directory to check the password for it.

### Search and bind

A host performs two main operations against a directory, both defined in RFC 4511:

- **Search.** The host asks: "Under `ou=people`, find entries whose `uid` is `alice`, and send me these attributes." This is how NSS lookups are answered. SSSD searches for the account and builds the same seven fields that `/etc/passwd` would have given.
- **Bind.** The host says: "I am this DN, and here is my password." The directory checks the password against its stored hash and answers yes or no. To verify a user's login, the host tries to bind *as that user* using the password they typed (RFC 4513 calls this a simple bind). Hosts also bind with a service account of their own to get permission to search.

A simple bind sends the password in plain text. Because of that, it must only ever travel inside an encrypted **Transport Layer Security (TLS)** connection (RFC 4513). Encryption can start from the first byte on port 636 — often called **LDAP over TLS (LDAPS)** — or be switched on with StartTLS on the standard port 389. A server that allows simple binds without TLS exposes every password to anyone who can capture network traffic along the path.

```show
title: "A login checked against the directory"
text: "Step through alice logging in to srv1, a host joined to the directory: NSS finds the account, then the directory checks the password."
simplifies: "SSSD runs on srv1 itself; it is drawn apart so you can see what it does. Its cache and the host's own bind for searching are folded into single steps; Kerberos, which many directories use instead of a password bind, is left out."
stage:
  nodes:
    alice: {at: [40, 130], icon: "🧑", label: "alice"}
    srv1: {at: [240, 130], kind: server, label: "srv1: login, NSS, PAM"}
    sssd: {at: [440, 130], kind: server, label: "SSSD (a service on srv1)"}
    ldap: {at: [660, 130], kind: server, label: "directory (LDAP)"}
  links:
    - alice-srv1
    - srv1-sssd
    - sssd-ldap
tables:
  "the login":
    columns: [question, answer]
    rows:
      - ["who is alice?", "…"]
      - ["right password?", "…"]
      - ["may she log in here?", "…"]
simulate:
  - caption: "alice types her name and password at srv1's login. To start her session, srv1 first needs her account: NSS checks /etc/passwd, which has no alice, so it moves on to its second source, sss."
    send: [{from: alice, to: srv1, label: "alice + password", color: "#1c7ed6"}]
  - caption: "NSS asks SSSD, which searches the directory for uid=alice. The directory returns her UID 1004, her home folder and her shell."
    send: [{from: srv1, to: sssd, label: "who is alice?", color: "#1c7ed6"}, {from: sssd, to: ldap, label: "search uid=alice", color: "#1c7ed6", at: 0.4}, {from: ldap, to: sssd, label: "uid 1004 …", color: "#2b8a3e", at: 1.2}]
    tables: {"the login": {set: [["who is alice?", "UID 1004, /home/alice, /bin/bash"]]}}
  - caption: "Next, PAM (the login checks, Step 4) asks SSSD whether the password is right. SSSD binds to the directory as alice over TLS (encrypted), and the directory compares the password with its own stored hash. srv1 never sees that hash."
    send: [{from: srv1, to: sssd, label: "check password", color: "#e8590c"}, {from: sssd, to: ldap, label: "bind as alice (TLS)", color: "#e8590c", at: 0.4}, {from: ldap, to: sssd, label: "bind ok", color: "#2b8a3e", at: 1.2}]
    ports: {ldap:sssd: {text: "bind ok", tone: ok}}
    tables: {"the login": {set: [["right password?", "yes, the directory says so"]]}}
  - caption: "PAM's account check then asks whether alice may log in on this host now. SSSD can limit which directory users a host lets in; alice is allowed."
    send: [{from: srv1, to: sssd, label: "may alice log in here?", color: "#1c7ed6"}, {from: sssd, to: srv1, label: "yes", color: "#2b8a3e", at: 0.6}]
    ports: {ldap:sssd: null}
    tables: {"the login": {set: [["may she log in here?", "yes"]]}}
  - caption: "Her session starts as UID 1004. Every server joined to this directory gets the same answer, so alice has the same number, and owns the same files, on all of them. Steps 3 and 4 below look at SSSD and PAM in detail."
    send: [{from: srv1, to: alice, label: "shell as uid 1004", color: "#2b8a3e"}]
    ports: {srv1:alice: {text: "logged in", tone: ok}}
```

## Step 3: SSSD between the host and the directory

Asking the directory server for every single lookup would be slow. A busy server looks up user and group names thousands of times a minute. It would also be fragile: if the network to the directory went down, nobody could log in. Even `ls -l` — which lists files in long format (`-l`) to show each file's owner and group names (as you run in `users-permissions-modes`) — could not translate UIDs into names.

SSSD is a local service that sits between the host and one or more directories to solve both problems (sssd(8)):

- **It caches.** Accounts and groups it looks up are stored locally for a while, so repeated lookups never leave the host. When `cache_credentials` is enabled, SSSD also saves a hash of each password that succeeded. That lets a user who has logged in before log in again even while the directory is unreachable (sssd.conf(5)).
- **It speaks the protocols.** SSSD handles the LDAP searches and binds over TLS, and can talk to Kerberos and Active Directory too (covered below). NSS and the login system only have to talk to SSSD locally.
- **It filters.** SSSD can restrict which directory users may log in to this host. Joining a server to the directory does not have to open it to the entire company.

Caching has a trade-off. A change made in the directory reaches a host only when its cached entry expires. Someone removed from a group may keep that membership on a host for a while, and a disabled account might still log in offline using its cached password. When a change must take effect immediately, administrators clear the cache for one user or for everyone using `sss_cache`.

```mermaid
sequenceDiagram
  participant P as Program on srv1
  participant S as SSSD
  participant C as SSSD cache
  participant D as Directory
  P->>S: who is alice?
  S->>C: fresh entry for alice?
  alt cached and not expired
    C-->>S: uid 1004 ...
  else missing or expired
    S->>D: search uid=alice
    D-->>S: entry
    S->>C: store
  end
  S-->>P: alice:x:1004:1004:...
```

Older hosts use simpler tools for the same job: `nslcd` for lookups and `pam_ldap` for passwords. They query the directory every time and keep no cache for offline logins.

```quiz
question: "Someone was removed from a group in the directory, yet on one server they still have that group's access for a while. What is the likely reason?"
choices:
  - text: "SSSD's cached entry for them hasn't expired yet"
    correct: true
    why: "SSSD caches users and groups; a directory change reaches the host when the cached entry expires."
  - text: "The directory change failed"
    why: "The change happened; other hosts with a fresh cache already see it."
  - text: "Groups can't be removed while a user is logged in"
    why: "The membership is read from SSSD's cache, which simply hasn't been refreshed yet."
```

## Step 4: PAM decides the login

Finding an account is NSS's job. Deciding whether a login may go ahead is the job of **Pluggable Authentication Modules (PAM)**.

Each program that logs people in (`login`, `su`, `sudo`, the **Secure Shell (SSH)** daemon) has a configuration file in `/etc/pam.d`. That file lists **modules** to run in four separate **stacks** — ordered lists of checks that run from top to bottom (pam.d(5)):

| Stack | Question | Example module |
|---|---|---|
| `auth` | Is this really alice? (password, key, one-time code) | `pam_unix` checks `/etc/shadow`; `pam_sss` asks SSSD |
| `account` | May alice log in here, now? (expired, locked, not allowed on this host) | `pam_unix` checks the shadow dates |
| `password` | How does alice change her password? | `pam_unix` writes a new hash |
| `session` | What to set up and tear down around the login | `pam_limits`, `pam_umask`, making a home folder |

Each line in a stack has a **control** that says how its result counts. The four classic controls are (pam.d(5)):

- **required:** must succeed, but the rest of the stack still runs so a failure does not reveal which step failed;
- **requisite:** must succeed, and a failure stops the stack immediately;
- **sufficient:** if it succeeds and no earlier `required` module failed, the stack succeeds immediately;
- **optional:** counts only if it is the only module in the stack.

Debian writes its shared stacks using the newer bracket syntax, which states the same rules explicitly. Its `common-auth` file reads:

```text
auth	[success=1 default=ignore]	pam_unix.so nullok
auth	requisite			pam_deny.so
auth	required			pam_permit.so
```

Each line has three parts: the stack (`auth`), the control, and the module (`pam_unix.so`, `pam_deny.so` or `pam_permit.so`) with any module options. Here, `success=1` means "if this succeeds, skip the next line", and `default=ignore` means "for any other result, move on to the next line". A correct password jumps over `pam_deny` (which always fails) and lands on `pam_permit` (which always succeeds). A wrong password falls through to `pam_deny`, where `requisite` stops the login right away.

When a host joins a directory, a `pam_sss` line is added ahead of `pam_unix`. The jump counts are adjusted so that either a local password or the directory password skips past `pam_deny`.

These four stacks explain behavior you saw in earlier labs. In lab `users-accounts-passwords`, an expired account was refused even with the right password: `auth` succeeded, then the `account` stack blocked it. In lab `users-permissions-limits`, resource limits arrived through `pam_limits` in the `session` stack. That is why a background service that never opens a PAM session does not get those limits.

## Where the big products fit

You will meet several directory products in practice, all built from the same pieces:

| Product | What it is |
|---|---|
| OpenLDAP | an open-source LDAP directory server |
| 389 Directory Server | the LDAP server behind FreeIPA and Red Hat Identity Management |
| FreeIPA | a directory with Kerberos, host enrollment, sudo rules and a web interface, managed as one; SSSD is its client |
| Microsoft Active Directory (AD) | Windows domains' directory: LDAP and Kerberos underneath; Linux hosts join it with SSSD (often through `realmd`) |

The Identity area runs these servers yourself: OpenLDAP and SSSD in `ldap-primer` and its labs, Kerberos in `krb-primer`, and Active Directory on Samba in a module that follows them.

Whichever product you use, the Linux host side looks the same: `sss` in `/etc/nsswitch.conf`, `pam_sss` in the PAM stacks and SSSD's own configuration in `/etc/sssd/sssd.conf`. Because `sssd.conf` may hold the host's own directory password, it must be readable by root only.

<details class="deeper"><summary>Going deeper: Kerberos</summary>

Many directories don't check passwords with an LDAP bind at all: they use **Kerberos**, where a user proves the password once and then shows a time-limited **ticket** to each server instead. `krb-primer` in the Identity area explains how, and its labs build a realm.

</details>

## Summary

- Accounts kept in files on every server drift apart. A directory stores each account once, and every server asks it.
- The Name Service Switch lists where to look for accounts, in order. The first source that answers wins, so a local account hides a directory account of the same name.
- getent asks the way programs do, so it shows what the host really sees, wherever the account came from.
- An LDAP directory is a tree of entries. Each entry has a distinguished name and a set of attributes.
- A search finds entries. A bind proves who is asking, and a host checks a user's password by binding as that user.
- A simple bind carries the password as it is, so it must travel only inside TLS.
- SSSD sits between the host and the directory. Its cache makes lookups fast and allows offline logins, and it also means a change in the directory can take a while to arrive.
- PAM decides the login with four stacks: who you are, whether you may come in now, how a password changes, and what a session sets up.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Directory | A central store that holds each account once for many servers | The problem with accounts in files |
| Name Service Switch (NSS) | The C library's ordered list of places to look accounts up | Step 1 |
| Lightweight Directory Access Protocol (LDAP) | The protocol hosts use to search a directory and to bind to it | Step 2 |
| Distinguished name (DN) | An entry's unique path in the directory tree | Step 2 |
| Attribute | A name with one or more values, stored in an entry | Step 2 |
| LDAP Data Interchange Format (LDIF) | A plain text format for directory entries, one attribute per line | Step 2 |
| Search | The operation that finds entries and returns their attributes | Step 2 |
| Bind | The operation that proves an identity, here with a password | Step 2 |
| System Security Services Daemon (SSSD) | A local service that asks the directory for the host and caches the answers | Step 3 |
| Pluggable Authentication Modules (PAM) | The library whose modules decide whether a login may go ahead | Step 4 |
| Stack | An ordered list of PAM modules that answers one question | Step 4 |
| Control | The part of a PAM line that says how its result counts | Step 4 |

## Check your understanding

1. `/etc/nsswitch.conf` says `passwd: files sss`, and someone made a local account `alice` on one server. The directory also has an `alice`. Which one does that server use?

   <details class="deeper"><summary>Answer</summary>

   The local one: NSS asks the sources in order and stops at the first answer. That server's alice may have a different UID from everyone else's.

   </details>

2. Why must a simple LDAP bind only travel over TLS?

   <details class="deeper"><summary>Answer</summary>

   A simple bind carries the password as it is. Without encryption, anyone who can see the traffic reads it.

   </details>

3. Bob was removed from the `finance` group in the directory ten minutes ago, but on one server `id bob` (which prints Bob's UID and group memberships, as in `users-accounts-groups`) still lists `finance`. What is the likely cause?

   <details class="deeper"><summary>Answer</summary>

   SSSD's cache: that server still holds bob's groups from before, until the cached entry expires or someone clears the cache.

   </details>

4. A password is right, yet the login fails with "account expired". Which PAM stack refused it?

   <details class="deeper"><summary>Answer</summary>

   The `account` stack. `auth` proved who the user is; `account` then decided they may not log in.

   </details>

## Where you'll see this

`users-troubleshooting` (a login that fails, read through its PAM stack and NSS lookups); `users-accounts-passwd-shadow` (`getent`); `users-accounts-passwords` (the account stack refusing an expired account); `users-permissions-limits` (`pam_limits` in the session stack); `hardening-ssh` (the SSH daemon's own PAM use).

## Reference

- [nsswitch.conf(5)](https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html): databases, sources and their order
- [GNU C Library manual, Name Service Switch](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html): name services once hacked into the C library with a fixed search order, and the design modeled on Solaris 2 (Step 1, Going deeper: from fixed lookups to the Name Service Switch)
- [getent(1)](https://man7.org/linux/man-pages/man1/getent.1.html): asking the databases the way programs do
- W. Yeong, T. Howes and S. Kille, ["Lightweight Directory Access Protocol"](https://www.rfc-editor.org/rfc/rfc1487.html), RFC 1487, July 1993: X.500 and DAP, the resource cost LDAP avoids, carrying protocol elements directly over TCP, names as strings, lightweight BER, aimed at simple browser and management applications, a complement to DAP, earlier efforts tied to particular implementations (Abstract, sections 1 and 2) (Introduction, Step 2 card)
- [RFC 4511](https://www.rfc-editor.org/rfc/rfc4511.html): LDAP operations, search and bind
- [RFC 4512](https://www.rfc-editor.org/rfc/rfc4512.html): the directory tree, entries, attributes, object classes and distinguished names
- [RFC 4513](https://www.rfc-editor.org/rfc/rfc4513.html): simple binds and why they need TLS, and StartTLS
- [RFC 4519](https://www.rfc-editor.org/rfc/rfc4519.html): the `uid`, `cn`, `sn`, `ou` and `dc` attributes
- L. Howard, [RFC 2307](https://www.rfc-editor.org/rfc/rfc2307.html), "An Approach for Using LDAP as a Network Information Service", March 1998, Experimental: its author, date and purpose (Abstract; section 1, Background and Motivation) (Introduction, Step 2), `posixAccount` and `posixGroup`, `uidNumber`, `gidNumber`, `homeDirectory`, `loginShell`, `memberUid`
- [RFC 2849](https://www.rfc-editor.org/rfc/rfc2849.html): the LDIF format
- [sssd(8)](https://man.archlinux.org/man/sssd.8.en) and [sssd.conf(5)](https://man.archlinux.org/man/sssd.conf.5.en): SSSD's role, its cache and `cache_credentials`
- [sss_cache(8)](https://man.archlinux.org/man/sss_cache.8.en): clearing SSSD's cache
- [SSSD documentation](https://sssd.io/docs/introduction.html): what SSSD is for and the products it connects to
- [pam.d(5)](https://man7.org/linux/man-pages/man5/pam.d.5.html): the four stacks, the control values and the bracket form
- srv1's `/etc/nsswitch.conf` and `/etc/pam.d/common-auth`: Debian 13's defaults, shown above
- [FreeIPA](https://www.freeipa.org/), [389 Directory Server](https://www.port389.org/) and [OpenLDAP](https://www.openldap.org/): the directory servers named
- [MIT Kerberos documentation](https://web.mit.edu/kerberos/krb5-latest/doc/): tickets instead of passwords (Going deeper)
