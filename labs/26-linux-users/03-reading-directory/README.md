# Accounts from a directory: LDAP and SSSD

The labs so far kept every account in local files on a single server. That breaks down in an office with forty servers and two hundred people. When someone joins, they need an account on twenty machines. When someone leaves, their access must disappear from every machine the same afternoon.

To solve this, organisations keep accounts in one central **directory**. On a Linux server, four pieces work together to use it:

- **A lookup router** tells programs whether to check local files, the directory, or both.
- **A directory protocol** lets servers search the directory and verify passwords.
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

The order matters: a local account with the same name as a directory account hides the directory one. That is helpful for `root` and system accounts, which should always come from local files. It is dangerous, however, if someone creates a local `alice` on one server by mistake.

The `getent` tool queries accounts the exact same way normal programs do (getent(1)). That makes it the right tool whenever you want to ask "does this host know this user?". Reading `/etc/passwd` shows only the first source (`files`), while `getent` follows `/etc/nsswitch.conf` and shows what every program on the host actually sees, wherever the account came from:

```console
getent passwd alice
```

- `getent`: asks the C library's Name Service Switch for an entry, instead of reading a file directly.
- `passwd`: the database to query, matching the `passwd:` line in `/etc/nsswitch.conf`.
- `alice`: the username to look up.

You run `getent passwd` in `users-accounts-passwd-shadow` and `users-troubleshooting`.

```mermaid
flowchart LR
  P[ls, id, login, sshd] -->|who is alice?| L[C library]
  L --> N{/etc/nsswitch.conf<br/>passwd: files sss}
  N -->|1. files| F[/etc/passwd]
  N -->|2. sss| S[SSSD]
  S --> C[(SSSD cache)]
  S -->|LDAP over TLS| D[(directory server)]
```

## Step 2: LDAP, the language of the directory

### Entries in a tree

Hosts talk to a directory server using the **Lightweight Directory Access Protocol (LDAP)**, defined in Request for Comments (RFC) 4511.

The directory itself is organised as a tree of **entries**. Each entry has a unique path called its **distinguished name (DN)** (RFC 4512). A DN reads from the specific entry up to the top of the tree, much like a postal address written from the house number out to the country:

```text
uid=alice,ou=people,dc=office,dc=example
```

Read it from right to left: the organisation `office.example` (each `dc` is a domain component), its organisational unit (`ou`) named `people`, and inside it the entry whose `uid` is `alice`.

### What an account looks like in LDAP

Each entry holds a set of **attributes** — a name paired with one or more values. Its `objectClass` values act like a form template: they declare which attributes the entry must have and which optional ones it may include.

For Unix accounts, the classic schema comes from RFC 2307: `posixAccount` and `posixGroup`. They mirror the fields of `/etc/passwd` and `/etc/group` one for one. Directory entries are often written in the **LDAP Data Interchange Format (LDIF)**, a plain text format with one attribute per line (RFC 2849). Here `cn` is the common name and `sn` is the surname (RFC 4519):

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

Compare the first entry with alice's line in `/etc/passwd` from lab `users-accounts-passwd-shadow`: username, UID, **group identifier (GID)**, full name, home folder and login shell. The second entry mirrors `/etc/group`: the `finance` group with GID `2001` and members `alice` and `carol` (`memberUid`). Notice that no password appears here. The directory keeps its own password hash, and a host never reads it. Instead, the host asks the directory to check the password for it.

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

These four stacks explain behaviour you saw in earlier labs. In lab `users-accounts-passwords`, an expired account was refused even with the right password: `auth` succeeded, then the `account` stack blocked it. In lab `users-permissions-limits`, resource limits arrived through `pam_limits` in the `session` stack. That is why a background service that never opens a PAM session does not get those limits.

## Where the big products fit

You will meet several directory products in practice, all built from the same pieces:

| Product | What it is |
|---|---|
| OpenLDAP | an open-source LDAP directory server |
| 389 Directory Server | the LDAP server behind FreeIPA and Red Hat Identity Management |
| FreeIPA | a directory with Kerberos, host enrolment, sudo rules and a web interface, managed as one; SSSD is its client |
| Microsoft Active Directory (AD) | Windows domains' directory: LDAP and Kerberos underneath; Linux hosts join it with SSSD (often through `realmd`) |

Whichever product you use, the Linux host side looks the same: `sss` in `/etc/nsswitch.conf`, `pam_sss` in the PAM stacks and SSSD's own configuration in `/etc/sssd/sssd.conf`. Because `sssd.conf` may hold the host's own directory password, it must be readable by root only.

<details class="deeper"><summary>Going deeper: Kerberos in one paragraph</summary>

Many directories do not check passwords with an LDAP bind at all. Instead, they use **Kerberos**, an older protocol from the Massachusetts Institute of Technology (MIT). Once a user proves their password, Kerberos issues a time-limited **ticket**. The user's computer then shows that ticket to each server instead of sending the password. The password never crosses the network, and one sign-on grants access to many servers. Active Directory and FreeIPA both work this way, keeping LDAP for searches, while SSSD handles the tickets on the host.

</details>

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
- [getent(1)](https://man7.org/linux/man-pages/man1/getent.1.html): asking the databases the way programs do
- [RFC 4511](https://www.rfc-editor.org/rfc/rfc4511): LDAP operations, search and bind
- [RFC 4512](https://www.rfc-editor.org/rfc/rfc4512): the directory tree, entries, attributes, object classes and distinguished names
- [RFC 4513](https://www.rfc-editor.org/rfc/rfc4513): simple binds and why they need TLS, and StartTLS
- [RFC 4519](https://www.rfc-editor.org/rfc/rfc4519): the `uid`, `cn`, `sn`, `ou` and `dc` attributes
- [RFC 2307](https://www.rfc-editor.org/rfc/rfc2307): `posixAccount` and `posixGroup`, `uidNumber`, `gidNumber`, `homeDirectory`, `loginShell`, `memberUid`
- [RFC 2849](https://www.rfc-editor.org/rfc/rfc2849): the LDIF format
- [sssd(8)](https://man.archlinux.org/man/sssd.8.en) and [sssd.conf(5)](https://man.archlinux.org/man/sssd.conf.5.en): SSSD's role, its cache and `cache_credentials`
- [sss_cache(8)](https://man.archlinux.org/man/sss_cache.8.en): clearing SSSD's cache
- [SSSD documentation](https://sssd.io/docs/introduction.html): what SSSD is for and the products it connects to
- [pam.d(5)](https://man7.org/linux/man-pages/man5/pam.d.5.html): the four stacks, the control values and the bracket form
- srv1's `/etc/nsswitch.conf` and `/etc/pam.d/common-auth`: Debian 13's defaults, shown above
- [FreeIPA](https://www.freeipa.org/), [389 Directory Server](https://www.port389.org/) and [OpenLDAP](https://www.openldap.org/): the directory servers named
- [MIT Kerberos documentation](https://web.mit.edu/kerberos/krb5-latest/doc/): tickets instead of passwords (Going deeper)
