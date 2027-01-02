# Who may do what

## Introduction

**What it is, and the problem it solves.** A Linux server is a shared space. On one machine, a web server, a database, a backup job and several people all work side by side. Each one needs to reach its own files and stay out of everyone else's. The answer Linux gives is the subject of this module: every person and every service is a user with a number, users are gathered into groups, and every file says which user and group it belongs to and what each may do with it. The kernel, the core of the operating system, checks those rules on every request, so a program can reach only what its user may reach.

**Where it came from.** The model is older than Linux, and it has hardly changed. When Dennis Ritchie and Ken Thompson of Bell Labs described their system, they wrote that each user "is assigned a unique user identification number", and that a file records the number of its owner ([Ritchie and Thompson, 1978](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html)). Their paper doesn't say why they chose a number over a name.

The same paper already describes the nine switches: each new file gets "a set of ten protection bits", nine of which give read, write and execute separately to the owner, to other members of the owner's group, and to everyone else. The tenth is the "run as owner" switch ([Ritchie and Thompson, 1978, section 3.5](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html)).

**Where it's used today.** Every process on a Linux system carries these numbers (credentials(7)), and the idea reaches well beyond servers. Android builds on the same Linux protection: it gives each app a unique user identifier (UID), the user number this module is about, and runs it in its own process, so that the kernel keeps apps apart with user and group IDs ([Android, Application Sandbox](https://source.android.com/docs/security/app-sandbox)). On a server, the same numbers keep a web server, a database and a backup job out of each other's files, as the section on services explains.

**Where this lesson fits.** This reading opens the module *Users, groups and permissions*, which follows the Linux shell module. After it, the series `users-accounts` makes and changes accounts, starting with `users-accounts-passwd-shadow`; the series `users-permissions` sets what those accounts may do, starting with `users-permissions-modes`; the readings `users-reading-directory` and `users-reading-pam` explain central directories and the login checks; and `users-troubleshooting` puts it all together in three tickets. The table near the end of this lesson lists each lab.

## Before you start

You don't need to know anything about accounts or permissions; each term is explained where it first appears. The lesson assumes only that you have typed commands in a Linux terminal and moved around its files and folders, as the Linux shell module teaches.

## The five pieces

Linux keeps the services and the people apart with five simple pieces:

- **Numbers for identity:** every user and group has a number, and the operating system tracks those numbers rather than names.
- **Rules on every file:** each file records who owns it and who may read, change or run it.
- **One decision-maker:** the **kernel** (the core of the operating system) checks those rules on every request.
- **One all-powerful account:** `root` skips those checks, so its power is split up and handed out carefully.
- **Plain text files:** on a standalone server, all accounts and rules live in a few files under `/etc`.

The labs in this module let you inspect and change each piece on a running server.

## Who is "who"? A number

### Names are for people

When you log in as `alice`, Linux does not carry the name around. It looks the name up once and uses a number from then on: the **user identifier (UID)**.

Every running program — called a **process** — carries the UID of the user it works for. Every file on disk records the UID of the user who owns it. When a process asks for a file, the kernel compares those two numbers. Names return only when a program needs to display something to you, such as a file listing, and looks the number up again.

Think of a staff badge with a number printed on it. The door reader does not know your name. It only checks your badge number against the list of numbers allowed through that door. The badge office keeps the table that maps each number to a person.

The design goes back to early Unix (see Introduction). Its consequence is the one this section ends with: whatever the account files say about names, the kernel decides by the number alone.

### Groups: one name for many people

A **group** is a named set of users. Like a user, it is tracked by a number: the **group identifier (GID)**. Groups let you share files with a team without listing each person on every file. For example, if the finance team's folder belongs to the group `finance`, everyone in `finance` gets that group's access.

Every process carries two kinds of group membership:

- **One primary group:** any new file the process creates is stamped with this group.
- **Supplementary groups:** extra groups the user belongs to, which also count when the kernel checks access.

On Debian, every new user gets a private group with the same name as their account. That private group is their primary group, so new files they create start out shared with nobody else.

### One catch: the number is the identity

Because the kernel only sees numbers, two accounts with the same UID are the same user to the kernel, whatever their names. If you delete an account while its files are still on disk, those files keep the old UID number. They now belong to a number with no name. If a later account gets that same UID, it inherits all of those files. Lab `users-accounts-passwd-shadow` shows both cases in action.

```quiz
question: "An account is deleted, but its files stay on disk. Months later a new account gets the same UID. Who owns the old files now?"
choices:
  - text: "The new account, because the kernel only records the number"
    correct: true
    why: "Files store the UID, not the name; whoever has that number now owns them."
  - text: "Nobody, because the owner was deleted"
    why: "The files still carry the old number. Once a new account has it, the kernel treats them as that account's."
  - text: "root, because orphaned files go to root"
    why: "Linux doesn't reassign files on its own; they keep the number they had."
```

## The kernel's one question

Every time a process opens, changes, runs or deletes a file, the kernel asks one question: may *this* process do *this* to *this* file? The answer comes from three things stored on the file: its owner, its group and its **mode** (nine yes-or-no switches).

Those nine switches are arranged as three sets of three. Each set belongs to one **class** of user:

- the file's **owner**;
- members of the file's **group**;
- **others**, meaning everyone else.

Each set has three switches: **read (`r`)**, **write (`w`)** and **execute (`x`)**. A dash (`-`) means a switch is off, so `rw-` means read and write are on, and execute is off. On a regular file, those three switches control reading it, changing it and running it as a program. On a folder, the same three letters mean listing the names inside, adding or removing names, and passing through to reach items inside.

**What nine switches can't say.** The nine switches also go back to early Unix (see Introduction), and their trade-off is one you meet throughout this module. Andreas Grünbacher, in his 2003 paper on Linux access control lists, calls the model "extremely simple" and enough for the permission needs that usually come up on Unix systems. But it has room for exactly one owner and one group, so anything finer needs a group made for it, or the access control lists described below ([Grünbacher, 2003](https://www.usenix.org/legacy/events/usenix03/tech/freenix03/full_papers/gruenbacher/gruenbacher_html/main.html)).

```mermaid
flowchart TD
  A[A process asks to read a file] --> B{Is it root?}
  B -- yes --> OK[Allowed]
  B -- no --> C{Is its user the file's owner?}
  C -- yes --> D[Use the owner's switches only]
  C -- no --> E{Is the file's group one of its groups?}
  E -- yes --> F[Use the group's switches only]
  E -- no --> G[Use the others' switches]
  D --> H{Is read switched on?}
  F --> H
  G --> H
  H -- yes --> OK
  H -- no --> NO[Permission denied]
```

The order matters. The kernel picks *one* class — the first one that matches — and stops there. Because of this, a file can allow its group to read it while denying its own owner. Even if the owner is in that group, the kernel still refuses them. It sounds odd until you remember the kernel is not adding up rights; it is picking one row from a table.

```show
title: "The kernel picks one class"
text: "Step through bob and carol asking to read the same file, plan.txt. Its mode is ----rwxr--: nothing for the owner, everything for the group, read for others."
simplifies: "One file and two people, from a real run in lab users-permissions-modes. Access control lists, which add named people, are left out."
scene: {type: table, from: "users-permissions-modes Part 1 on srv1: ls -l /srv/notes and cat as bob and carol"}
tables:
  "plan.txt (owner bob, group alpha)":
    columns: [class, who is in it, switches]
    rows:
      - [owner, bob, "---"]
      - [group (alpha), "bob, carol", rwx]
      - [others, everyone else, "r--"]
  "who gets what":
    columns: [person, row the kernel used, cat plan.txt]
    rows: []
simulate:
  - caption: "ls -l shows the file: ----rwxr-- bob alpha. The owner's three switches are all off; the group alpha may read, write and run it. bob is the owner and also in alpha."
    mark: {"plan.txt (owner bob, group alpha)": {owner: info, group (alpha): info}}
  - caption: "bob asks to read. He is the owner, so the kernel uses the owner row only: ---. It never looks at the group row, though he is in alpha."
    tables: {"who gets what": {set: [[bob, owner, "Permission denied"]]}}
    mark: {"plan.txt (owner bob, group alpha)": {owner: bad, group (alpha): muted}, "who gets what": {bob: bad}}
  - caption: "carol is not the owner. alpha is one of her groups, so the kernel uses the group row: rwx. She reads the file."
    tables: {"who gets what": {set: [[carol, group (alpha), "plan for the alpha launch"]]}}
    mark: {"plan.txt (owner bob, group alpha)": {owner: null, group (alpha): ok}, "who gets what": {carol: ok}}
  - caption: "One file, two answers. The kernel picks the first row that fits each person and reads only that row. It never adds rights from two rows together, so the owner is refused while his group may read."
    mark: {"plan.txt (owner bob, group alpha)": {group (alpha): null}}
```

Three extra switches change how a file or folder behaves, rather than who may use it:

- **Run as owner:** makes a program run with its file owner's UID, no matter who starts it. That is how you can change your own password even though only `root` may write the password file.
- **Inherit group:** makes a shared folder stamp its own group onto every new file created inside it.
- **Protect others' files:** stops users from deleting each other's files in a shared folder everyone can write to. That is why everyone can use the temporary folder safely.

**Why "run as owner" was invented.** The problem was a file that people should use, but only in one controlled way. Dennis Ritchie and Ken Thompson of Bell Labs, describing early Unix, give the example of an accounting file "that should neither be read nor changed except by the program itself". With only the nine switches, the owner can either let you read the whole file or not at all. The tenth switch lets the owner hand out a program instead: while it runs, it has the owner's rights, and it does only what its author wrote ([Ritchie and Thompson, 1978, section 3.5](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html)).

The cost, in this lesson's own reading: a program that runs as its owner must never let the person who started it steer it somewhere else.

Lab `users-permissions-umask-special` covers each of these three switches in turn. It also tells the story of the patent on "run as owner".

Sometimes one owner and one group are not enough. In that case, an **access control list** lets you add extra named people and groups to a file, each with their own switches (lab `users-permissions-acls`).

```quiz
question: "A file's mode is ----r-----, its owner is bob, and its group is staff. bob is in staff. Can bob read it?"
choices:
  - text: "No: he is the owner, so only the owner's switches count, and they are all off"
    correct: true
    why: "The kernel picks the first class that matches and stops there; it doesn't add up rights."
  - text: "Yes, through the group"
    why: "The group row is never looked at for bob, because the owner row matched first."
  - text: "Yes, owners can always read their files"
    why: "Owners can change the mode with chmod, but until they do, the owner's switches decide."
```

## Root: the account the kernel trusts

### What makes root special

The account named `root` has UID 0. When the kernel sees a process with UID 0, it skips the permission check altogether. Root can read and change any file, become any user, open low-numbered network ports, load or stop kernel features and much more. The power belongs to the number 0, not the name `root`: any account given UID 0 is just as powerful.

That is why administrators use root sparingly. A mistake made as root has no safety net. Worse, if an attacker takes over a program running as root, they gain control of the entire server.

Why have such an account at all? Ritchie and Thompson's paper gives a practical use: some jobs must see every file, and its example is programs that "dump and reload the file system", that is, back it up and restore it, "without unwanted interference from the protection system" ([Ritchie and Thompson, 1978, section 3.5](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html)). This lesson's own reading of the cost: every such job holds all of root's power at once, which the tools in the next section try to narrow.

### Splitting the power

Modern Linux splits root's power into separate pieces called **capabilities**, such as "bind to a low port" or "ignore file permissions". That way, a program can receive only the single privilege it needs.

The split is a Linux addition. Traditional Unix knew only two kinds of process: those with an **effective UID** (the UID whose rights the process uses) of 0, which "bypass all kernel permission checks", and all the others. Starting with Linux 2.2, the kernel divides root's privileges into separate units, and since Linux 2.6.24 a capability can be attached to a program file, so the program can be given a single privilege without running as root ([capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html)).

In day-to-day work, though, administrators usually reach root's power in two ways:

- **`su` ("substitute user"):** starts a whole command-line session (shell) as root, once you enter root's password.
- **`sudo`:** runs a single command as root once you enter *your own* password, if a policy allows you that command. It also logs every use under your account name.

Many servers — including the lab servers in this module — have no root password at all. On those machines, `sudo` is the only way in, and its policy file decides who may run what. Lab `users-accounts-sudo` walks you through writing that policy. It also tells where sudo came from.

## Why a service gets an account of its own

A web server reads website files and answers requests from strangers on the internet all day. If it ran as root, any bug that let an attacker steer it would expose every file on the machine.

Instead, each service runs as its own **system account**. On Debian, a system account is a user with a low UID (below 1000), no password, no personal home folder and no way to log in. The service can touch only what that account is allowed to reach, and nothing more.

Giving each person and program only the access it needs is called **least privilege**. Accounts, groups and permissions are how a Linux server puts that rule into practice. When something fails with "permission denied", they are the first place an administrator looks.

```mermaid
flowchart LR
  subgraph people [People: UID 1000 and up]
    alice[alice]
    carol[carol]
  end
  subgraph services [Services: UID below 1000]
    www[www-data: the web server]
    backup[backupd: the backup job]
  end
  root[root: UID 0]
  alice -- sudo, if the policy allows --> root
  carol -- sudo, if the policy allows --> root
  www -.->|its own files only| site[(website files)]
  backup -.->|its own files only| bk[(backups)]
```

## Where it is all written down

On a server that keeps its own accounts, all of this lives in a few plain text files inside the configuration folder `/etc`. Each file has one line per account or group, with fields separated by colons:

| File | Holds | Who may read it |
|---|---|---|
| `/etc/passwd` | each account's name, UID, primary group, full name, home folder and login program | everyone, because every program needs to turn numbers into names |
| `/etc/shadow` | each account's scrambled password and its expiry and aging dates | only root and the `shadow` group |
| `/etc/group` | each group's name, GID and members | everyone |
| `/etc/gshadow` | each group's administrators and optional password | only root and `shadow` |
| `/etc/sudoers` and `/etc/sudoers.d` | who may run what through `sudo` | only root |

The card reads one account, `alice`, in the three account files, as they look on a lab server.

```show
title: "One account, three files"
text: "Step through alice's line in /etc/passwd, /etc/shadow and /etc/group. The arrows follow her group number from the account file to the group file."
simplifies: "Each line is cut to a few of its fields, and the hash is cut short, as in the lab's own output."
scene:
  type: table
  refs: {"/etc/passwd (everyone may read)": {group no. (GID): "/etc/group (everyone may read)"}}
  from: "users-accounts-passwd-shadow Part 1 on srv1: grep '^alice:' /etc/passwd /etc/shadow /etc/group"
tables:
  "/etc/passwd (everyone may read)":
    columns: [name, password, user no. (UID), group no. (GID), home]
    rows: []
  "/etc/shadow (only root)":
    columns: [name, hashed password, last change (day)]
    rows: []
  "/etc/group (everyone may read)":
    columns: [group no. (GID), name, members]
    rows: []
simulate:
  - caption: "/etc/passwd: alice is user number 1000 with main group 1000 and home /home/alice. Every program may read this file, to turn numbers into names."
    tables: {"/etc/passwd (everyone may read)": {set: [[alice, x, "1000", "1000", /home/alice]]}}
    mark: {"/etc/passwd (everyone may read)": {alice: info}}
  - caption: "The x in the password field means: the hash is in /etc/shadow. There, alice's line holds the hash (yescrypt, $y$) and the day of her last change, 20802. Only root may read it."
    tables: {"/etc/shadow (only root)": {set: [[alice, "$y$j9T$3o0B...", "20802"]]}}
    mark: {"/etc/passwd (everyone may read)": {alice: {password: warn}}, "/etc/shadow (only root)": {alice: {hashed password: warn}}}
  - caption: "Her group number, 1000, leads to /etc/group: a group named alice, with no extra members. Debian gives every new user a private group of their own."
    tables: {"/etc/group (everyone may read)": {set: [["1000", alice, ""]]}}
    mark: {"/etc/passwd (everyone may read)": {alice: {group no. (GID): ok}}, "/etc/group (everyone may read)": {"1000": ok}}
```

### Why the passwords left /etc/passwd

`/etc/passwd` keeps its name for historical reasons: it once stored the passwords too, and real accidents drove them out of it. In the early 1960s, on the Compatible Time-Sharing System of the Massachusetts Institute of Technology (MIT), one administrator was editing the password file while another edited the daily message that every terminal printed at login. A software error swapped the two editors' temporary files, so for a while the password file was printed on every terminal. Robert Morris and Ken Thompson of Bell Labs retold the story in 1979, in their history of how Unix password security came to be designed.

Their answer was to **never store the password at all: keep only a one-way scrambled form of it, and scramble whatever the user types at login to compare the two**. The scrambled form is called a **hash**. Nothing in the file was the password itself, so every program that turns numbers into names could still read it. But anyone who can read a file can copy it and guess offline.

In a sample of 3,289 real passwords, Morris and Thompson found that 2,831 of them, 86%, were short strings or words from dictionaries and name lists. A dictionary search that ran for five minutes found about a third. So they made the scramble slower, added a random 12-bit **salt** (so one guess can't be checked against every account at once), and wrote that even the scrambled passwords were worth hiding.

Linux took that last step: **the hashes moved to `/etc/shadow`, which regular users can't read**, and `/etc/passwd` keeps only an `x` in the password field, as the card above showed. Today only root and the `shadow` group can read the hashes, so offline guessing has to start with breaking into root.

```show
title: "Where the password lived"
text: "Step through three designs, each one closing the leak the one before it left open."
simplifies: "Three moments from Morris and Thompson's 1979 history and today's shadow(5). The salt, the slower scramble and the many systems in between are left out."
stage:
  nodes:
    admins: {at: [40, 30], kind: host, label: administrators}
    file: {at: [280, 130], icon: "📄", label: the password file}
    terms: {at: [40, 230], kind: host, label: every terminal}
    progs: {at: [520, 30], kind: host, label: every program}
    guesser: {at: [520, 230], kind: host, label: someone guessing offline}
    shadow: {at: [760, 230], icon: "🔒", label: /etc/shadow}
  links: [admins-file, file-terms, file-progs, file-guesser, guesser-shadow]
tables:
  "the password file":
    columns: [system, holds, who may read it, what went wrong]
    rows: []
simulate:
  - caption: "MIT's Compatible Time-Sharing System, early 1960s: the password file held the passwords themselves. An editor bug swapped two temporary files, and the file was printed on every terminal at login (Morris and Thompson, 1979)."
    send:
      - {from: admins, to: file, label: editing}
      - {from: file, to: terms, label: the passwords, color: "#c92a2a", at: 0.8}
    ports: {terms:file: {text: printed at login, tone: bad}}
    tables: {"the password file": {set: [[MIT time-sharing, the passwords, administrators, printed on every terminal]]}}
  - caption: "Unix keeps only a one-way scrambled form, so nothing in the file is a password. Every program may read it, to turn numbers into names."
    send: [{from: file, to: progs, label: names and numbers}]
    ports: {terms:file: null, progs:file: {text: everyone reads, tone: info}}
    tables: {"the password file": {set: [[Unix, scrambled passwords, everyone, "(nothing yet)"]]}}
  - caption: "But a readable file can be copied and guessed offline. Of 3,289 real passwords, 2,831 (86%) were short strings or dictionary words."
    send: [{from: file, to: guesser, label: a copy, color: "#c92a2a"}]
    ports: {guesser:file: {text: 86% guessable, tone: bad}}
    tables: {"the password file": {set: [[Unix, scrambled passwords, everyone, 86% guessable offline]]}}
  - caption: "Linux moves the hashes to /etc/shadow, which regular users can't read, and leaves an x in /etc/passwd (shadow(5)). In the end, guessing offline needs root first."
    send: [{from: guesser, to: shadow, label: "the hashes?", color: "#c92a2a", drop: root only}]
    ports: {guesser:file: null, file:guesser: {text: "x, no hash", tone: ok}, shadow:guesser: {text: root and shadow, tone: ok}}
    tables: {"the password file": {set: [[Linux /etc/passwd, "x (no hash)", everyone, "-"], [Linux /etc/shadow, the hashes, root and shadow group, "-"]]}}
```

Linux never stores your actual password. It stores only the hash, and compares hashes each time you log in (lab `users-accounts-passwords`).

Larger organizations do not copy these files onto every server. Instead, they store accounts once in a central **directory** that every server asks. When someone joins or leaves, administrators make the change in one place. The reading `users-reading-directory` explains how a Linux server uses a central directory alongside, or instead of, local files.

## Limits: how much, not only what

Permissions answer "may you?". Some questions are about "how much?": how many files one program may keep open, how large a crash dump it may write, or how many programs one user may run at once.

The kernel tracks these **resource limits** for every process. A login sets them for each user so that one runaway program cannot starve everyone else on the machine (lab `users-permissions-limits`). That lab also tells where the limits came from.

## How this module's labs fit together

| Lab | You will |
|---|---|
| `users-accounts-passwd-shadow` | read the account files field by field, add and remove accounts |
| `users-accounts-passwords` | set passwords, give them a lifetime, lock an account |
| `users-accounts-groups` | make groups and see when a membership takes effect |
| `users-accounts-sudo` | hand out root's power with sudo instead of root's password |
| `users-permissions-modes` | set read, write and execute, and owners, on files and folders |
| `users-permissions-umask-special` | choose what new files get, and use the three special switches |
| `users-permissions-acls` | give one more person access with an access control list |
| `users-permissions-limits` | cap what a user's programs may use, and set things every login gets |
| `users-reading-directory` | (reading) accounts from a central directory |
| `users-troubleshooting` | find out why someone can't log in, write or use sudo |

This module covers the users and groups, permissions and privileged access topics of three major Linux certifications:

- the Linux Professional Institute (LPI) LPIC-1 exam (objectives 104.5, 107.1 and 110.1);
- the Red Hat Certified System Administrator (RHCSA) exam (users and groups, privileged access, standard and default permissions);
- the Linux Foundation Certified System Administrator (LFCS) exam (users and groups).

It teaches the underlying topics rather than the exams themselves.

## Summary

- Linux identifies users and groups by number. Names are for people, and two accounts with the same UID are one user to the kernel.
- Every file records an owner, a group and a mode: nine switches for read, write and execute, in three sets.
- The kernel picks the first class that fits the process (owner, then group, then others) and uses only that class's switches. It never adds up rights.
- Three extra switches change behavior: run a program as its owner, give new files the folder's group, and protect others' files in a shared folder.
- UID 0 skips the permission check. Capabilities split that power into pieces, and sudo hands it out one command at a time.
- Each service runs as a system account of its own, so a break-in reaches only what that account may touch.
- Accounts live in a few text files under /etc. Everyone may read the account file, but only root and the shadow group may read the hashes.
- Permissions answer "may you?"; resource limits answer "how much?".

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| User identifier (UID) | The number the kernel uses for a user | Who is "who"? A number |
| Group identifier (GID) | The number the kernel uses for a group | Who is "who"? A number |
| Process | A running program; it carries the UID of the user it works for | Who is "who"? A number |
| Primary group | The one group stamped on the new files a process creates | Who is "who"? A number |
| Mode | The nine yes-or-no switches stored on a file | The kernel's one question |
| Class | Owner, group or others: the set of switches that applies to a process | The kernel's one question |
| Root | The account with UID 0, which skips the permission check | Root: the account the kernel trusts |
| Capability | One separate piece of root's power | Root: the account the kernel trusts |
| System account | An account for a service, with a low UID and no way to log in | Why a service gets an account of its own |
| Least privilege | Giving each person and program only the access it needs | Why a service gets an account of its own |
| Hash | The one-way scrambled form of a password | Where it is all written down |
| Resource limit | A cap on how much a process may use | Limits: how much, not only what |

## Check your understanding

1. Two lines in the account file have different names but the same UID. Which of them owns a file the second one creates?

   <details class="deeper"><summary>Answer</summary>

   Both, as far as the kernel is concerned: it stores only the number. Programs that show a name will print the first name they find for that number.

   </details>

2. A file lets its group read it, but not its owner. The owner is in the group. Can the owner read it?

   <details class="deeper"><summary>Answer</summary>

   No. The kernel picks the first class that fits, and the owner fits "owner" first, so only the owner's switches count.

   </details>

3. Why doesn't a web server run as root, when root could read every file it needs?

   <details class="deeper"><summary>Answer</summary>

   Because anyone who takes it over would get root's power over the whole machine. As its own account, a takeover reaches only what that account may touch.

   </details>

4. Why is the scrambled password not kept in the file everyone can read?

   <details class="deeper"><summary>Answer</summary>

   Anyone could copy the hashes and guess passwords offline, at their own pace. In a file only root can read, they first have to break in as root.

   </details>

## Where you'll see this

`users-accounts-passwd-shadow`, `users-accounts-passwords`, `users-accounts-groups`, `users-accounts-sudo`, `users-permissions-modes`, `users-permissions-umask-special`, `users-permissions-acls`, `users-permissions-limits`, `users-reading-directory` and `users-troubleshooting`; and every later Linux module, whose services run as their own accounts.

## Reference

- [credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html): user and group IDs of a process, primary and supplementary groups (Introduction, Who is "who"?)
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html): the permission check, owner then group then others, and what r, w and x mean on folders
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): what UID 0 skips, root's power split into capabilities from Linux 2.2, and file capabilities since Linux 2.6.24
- [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the mode bits, including setuid, setgid and sticky
- [Android, Application Sandbox](https://source.android.com/docs/security/app-sandbox): a unique UID for each app, its own process, and the kernel keeping apps apart with user and group IDs (Introduction)
- D. M. Ritchie and K. Thompson, ["The UNIX Time-Sharing System"](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html), The Bell System Technical Journal 57(6), July-August 1978, a revision of the Communications of the ACM article of July 1974: user identification numbers, the ten protection bits, set-user-ID and its accounting-file example, the super-user (section 3.5) (Introduction, The kernel's one question, Root)
- Andreas Grünbacher, ["POSIX Access Control Lists on Linux"](https://www.usenix.org/legacy/events/usenix03/tech/freenix03/full_papers/gruenbacher/gruenbacher_html/main.html), SuSE Labs, USENIX 2003: the traditional model is "extremely simple" and enough for the usual cases
- Robert Morris and Ken Thompson, ["Password Security: A Case History"](https://wolfram.schneider.org/bsd/7thEdManVol2/password/password.pdf), Communications of the ACM 1979 (copy from the 7th Edition Unix manual): the MIT time-sharing password file printed on every terminal, storing only the encrypted form, the 3,289-password sample (2,831, 86%), slower encryption, the 12-bit salt, and hiding even the encrypted passwords (sections Prologue, The First Scheme, Attacks on the First Approach, Improvements to the First Approach, Conclusions)
- [passwd(5)](https://man7.org/linux/man-pages/man5/passwd.5.html), [shadow(5)](https://man7.org/linux/man-pages/man5/shadow.5.html), [group(5)](https://man7.org/linux/man-pages/man5/group.5.html) and [gshadow(5)](https://man7.org/linux/man-pages/man5/gshadow.5.html): the account files and who may read them
- [login.defs(5)](https://manpages.debian.org/trixie/login.defs/login.defs.5.en.html): Debian's numbering of people and system accounts, and private groups
- [sudo(8)](https://man7.org/linux/man-pages/man8/sudo.8.html) and [su(1)](https://man7.org/linux/man-pages/man1/su.1.html): the two ways to act as root
- [getrlimit(2)](https://man7.org/linux/man-pages/man2/getrlimit.2.html): resource limits (Limits)
- [LPI LPIC-1 exam 101 objectives](https://www.lpi.org/our-certifications/exam-101-objectives/) and [exam 102 objectives](https://www.lpi.org/our-certifications/exam-102-objectives/), [Red Hat EX200](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam), [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the certification objectives mapped above
