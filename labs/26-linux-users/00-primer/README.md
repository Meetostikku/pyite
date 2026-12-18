# Who may do what

A Linux server is a shared space. On one machine, a web server, a database, a backup job and several people all work side by side. Each one needs to reach its own files and stay out of everyone else's.

Linux keeps them apart with five simple pieces:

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

### Groups: one name for many people

A **group** is a named set of users. Like a user, it is tracked by a number: the **group identifier (GID)**. Groups let you share files with a team without listing each person on every file. For example, if the finance team's folder belongs to the group `finance`, everyone in `finance` gets that group's access.

Every process carries two kinds of group membership:

- **One primary group:** any new file the process creates is stamped with this group.
- **Supplementary groups:** extra groups the user belongs to, which also count when the kernel checks access.

On Debian, every new user gets a private group with the same name as their account. That private group is their primary group, so new files they create start out shared with nobody else.

### One catch: the number is the identity

Because the kernel only sees numbers, two accounts with the same UID are the same user to the kernel, whatever their names. If you delete an account while its files are still on disk, those files keep the old UID number. They now belong to a number with no name. If a later account gets that same UID, it inherits all of those files. Lab `users-accounts-passwd-shadow` shows both cases in action.

## The kernel's one question

Every time a process opens, changes, runs or deletes a file, the kernel asks one question: may *this* process do *this* to *this* file? The answer comes from three things stored on the file: its owner, its group and its **mode** (nine yes-or-no switches).

Those nine switches are arranged as three sets of three. Each set belongs to one **class** of user:

- the file's **owner**;
- members of the file's **group**;
- **others**, meaning everyone else.

Each set has three switches: **read (`r`)**, **write (`w`)** and **execute (`x`)**. A dash (`-`) means a switch is off, so `rw-` means read and write are on, and execute is off. On a regular file, those three switches control reading it, changing it and running it as a program. On a folder, the same three letters mean listing the names inside, adding or removing names, and passing through to reach items inside.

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
text: "Step through three people asking to read the same file: its owner, a member of its group, and someone else."
simplifies: "The file's mode here is rw- for the owner, r-- for the group and --- for others. Access control lists, which add named people, are left out."
stage:
  nodes:
    alice: {at: [60, 40], icon: "🧑", label: "alice (owner)"}
    carol: {at: [60, 130], icon: "🧑", label: "carol (in finance)"}
    dave: {at: [60, 220], icon: "🧑", label: "dave (neither)"}
    kernel: {at: [300, 130], kind: server, label: "kernel"}
    file: {at: [520, 130], icon: "📄", label: "budget (alice, finance)"}
  links:
    - alice-kernel
    - carol-kernel
    - dave-kernel
    - kernel-file
tables:
  "who gets what":
    columns: [person, class, switches, "may read?"]
    rows: []
simulate:
  - caption: "alice owns the file, so the owner's three switches (read, write, execute) apply: rw-. She may read and change it."
    send: [{from: alice, to: kernel, label: "read", color: "#1c7ed6"}, {from: kernel, to: file, label: "owner: rw-", color: "#2b8a3e", at: 0.5}]
    tables: {"who gets what": {set: [[alice, owner, "rw-", "yes"]]}}
  - caption: "carol isn't the owner, but finance is one of her groups, so the group's switches apply: r--. She may read, not change."
    send: [{from: carol, to: kernel, label: "read", color: "#1c7ed6"}, {from: kernel, to: file, label: "group: r--", color: "#2b8a3e", at: 0.5}]
    tables: {"who gets what": {set: [[carol, group, "r--", "yes"]]}}
  - caption: "dave is neither, so he is 'others': ---. The kernel refuses before the file is even opened."
    send: [{from: dave, to: kernel, label: "read", color: "#1c7ed6"}]
    ports: {kernel:dave: {text: "Permission denied", tone: bad}}
    tables: {"who gets what": {set: [[dave, others, "---", "no"]]}}
  - caption: "One file, three answers. For each person the kernel used the first class that matched and only that class's three switches; it never adds rights from two classes together. That is why the table has one row per person, and why an owner can be refused even when the group may read."
    ports: {kernel:alice: {text: "owner row", tone: ok}, kernel:carol: {text: "group row", tone: ok}}
```

Three extra switches change how a file or folder behaves, rather than who may use it:

- **Run as owner:** makes a program run with its file owner's UID, no matter who starts it. That is how you can change your own password even though only `root` may write the password file.
- **Inherit group:** makes a shared folder stamp its own group onto every new file created inside it.
- **Protect others' files:** stops users from deleting each other's files in a shared folder everyone can write to. That is why everyone can use the temporary folder safely.

Lab `users-permissions-umask-special` covers each of these three switches in turn.

Sometimes one owner and one group are not enough. In that case, an **access control list** lets you add extra named people and groups to a file, each with their own switches (lab `users-permissions-acls`).

## Root: the account the kernel trusts

### What makes root special

The account named `root` has UID 0. When the kernel sees a process with UID 0, it skips the permission check altogether. Root can read and change any file, become any user, open low-numbered network ports, load or stop kernel features and much more. The power belongs to the number 0, not the name `root`: any account given UID 0 is just as powerful.

That is why administrators use root sparingly. A mistake made as root has no safety net. Worse, if an attacker takes over a program running as root, they gain control of the entire server.

### Splitting the power

Modern Linux splits root's power into separate pieces called **capabilities**, such as "bind to a low port" or "ignore file permissions". That way, a program can receive only the single privilege it needs.

In day-to-day work, though, administrators usually reach root's power in two ways:

- **`su` ("substitute user"):** starts a whole command-line session (shell) as root, once you enter root's password.
- **`sudo`:** runs a single command as root once you enter *your own* password, if a policy allows you that command. It also logs every use under your account name.

Many servers — including the lab servers in this module — have no root password at all. On those machines, `sudo` is the only way in, and its policy file decides who may run what. Lab `users-accounts-sudo` walks you through writing that policy.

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
| `/etc/shadow` | each account's scrambled password and its expiry and ageing dates | only root and the `shadow` group |
| `/etc/group` | each group's name, GID and members | everyone |
| `/etc/gshadow` | each group's administrators and optional password | only root and `shadow` |
| `/etc/sudoers` and `/etc/sudoers.d` | who may run what through `sudo` | only root |

`/etc/passwd` keeps its name for historical reasons: it once stored scrambled passwords too. Because every program needs to read `/etc/passwd`, anyone on the machine could copy those scrambled passwords and guess them offline. To stop that, the scrambled passwords moved to `/etc/shadow`, which only root and the `shadow` group can read.

Linux never stores your actual password. It stores a one-way scramble of it, called a **hash**, and compares hashes each time you log in (lab `users-accounts-passwords`).

Larger organisations do not copy these files onto every server. Instead, they store accounts once in a central **directory** that every server asks. When someone joins or leaves, administrators make the change in one place. The reading `users-reading-directory` explains how a Linux server uses a central directory alongside, or instead of, local files.

## Limits: how much, not only what

Permissions answer "may you?". Some questions are about "how much?": how many files one program may keep open, how large a crash dump it may write, or how many programs one user may run at once.

The kernel tracks these **resource limits** for every process. A login sets them for each user so that one runaway program cannot starve everyone else on the machine (lab `users-permissions-limits`).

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

- [credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html): user and group IDs of a process, primary and supplementary groups
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html): the permission check, owner then group then others, and what r, w and x mean on folders
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): what UID 0 skips, and root's power split into capabilities
- [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the mode bits, including setuid, setgid and sticky
- [passwd(5)](https://man7.org/linux/man-pages/man5/passwd.5.html), [shadow(5)](https://man7.org/linux/man-pages/man5/shadow.5.html), [group(5)](https://man7.org/linux/man-pages/man5/group.5.html) and [gshadow(5)](https://man7.org/linux/man-pages/man5/gshadow.5.html): the account files and who may read them
- [login.defs(5)](https://manpages.debian.org/trixie/login.defs/login.defs.5.en.html): Debian's numbering of people and system accounts, and private groups
- [sudo(8)](https://man7.org/linux/man-pages/man8/sudo.8.html) and [su(1)](https://man7.org/linux/man-pages/man1/su.1.html): the two ways to act as root
- [getrlimit(2)](https://man7.org/linux/man-pages/man2/getrlimit.2.html): resource limits
- [LPI LPIC-1 exam 101 objectives](https://www.lpi.org/our-certifications/exam-101-objectives/) and [exam 102 objectives](https://www.lpi.org/our-certifications/exam-102-objectives/), [Red Hat EX200](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam), [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the certification objectives mapped above
