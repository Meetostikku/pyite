# The account files and useradd

## Introduction

**What it is, and the problem it solves.** Every account on a Linux server has to be written down somewhere: its name and user identifier (UID), the number the kernel knows it by, its password, its groups, its home folder and the program it starts at login. On a server that keeps its own accounts, that record is three plain text files under `/etc`, and `useradd`, `usermod` and `userdel` are the tools that change them without breaking a line. This lab reads those files field by field and uses those tools.

**Where it came from.** The primer `users-primer` tells the longer story: early Unix gave every user a number and every file nine permission bits, and the password hashes later left the file everyone may read. On Linux, that move came from a separate package, the Shadow Suite, written by Julianne F. Haugh. A Linux Shadow Password HOWTO of April 1996 says that most Linux distributions of the time, Slackware 2.3 and 3.0 among them, did not install it by default. One reason it gives: the original suite's copyright notices were unclear about redistribution for a fee, until its maintainer, Marek Michalkiewicz, received the code under a Berkeley Software Distribution (BSD) style license ([Linux Shadow Password HOWTO](https://github.com/shadow-maint/shadow/blob/master/doc/HOWTO), sections 2 and 3.1).

**Where it's used today.** The same project lives on as shadow-utils, which maintains `useradd`, `usermod`, `userdel`, the group tools and the checks on the password and shadow files ([shadow-utils README](https://github.com/shadow-maint/shadow/blob/master/README.md)). They are the tools this lab runs on Debian 13.

**Where this lab fits.** This is the first lab of the series `users-accounts`, and the module's first hands-on lab, after the primer `users-primer`. The accounts it makes and changes carry on through `users-accounts-passwords`, `users-accounts-lockout`, `users-accounts-groups` and `users-accounts-sudo`.

## Before you start

- `shell-first-steps-users-processes`: root, `id` and the permission string.
- `shell-files-tree`: reading a line of `ls -l` and the Filesystem Hierarchy Standard.

The primer `users-primer` explains users, groups, root and least privilege in plain words. This lab puts those ideas to work on a running server.

## Scenario

You look after `srv1`, the office's Linux server. Four things are waiting for you today:

- Carol Diaz, a new IT administrator, starts today and needs an account.
- The backup job needs an account of its own.
- Erin Walsh has left the company, so her account must go.
- A security scan says the server has "more than one root".

In this lab you read the three files that hold every account, then add, check and remove accounts.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

Open a terminal on `srv1` from the topology. You are `root`.

**What's real here.** `srv1` is a lab container that runs systemd as its first process, as a real server does. The account files, `useradd`, `userdel` and every output you see are the real Debian 13 ones, so everything you learn here works the same on a physical server. Two things differ. A container has no kernel of its own: it borrows the kernel of the lab's virtual machine (VM), so the "kernel" in this lab's pictures is that shared one. And nobody logs in over the network or at a console here: you test a login with `su` from root's terminal, which runs the same account checks.

## Concepts for this lab

### A user is a number

To the kernel, a user is not a name but a number: the **user identifier (UID)**. Every process carries the UID of the user it runs for. Every file records the UID of its owner. When a process opens a file, the kernel compares those two numbers; it never looks at a name.

Names exist for people. Whenever a program shows you a name, it has looked the number up in a list.

A **group** is a named set of users. It too is a number, the **group identifier (GID)**. Every account has one **primary group**, which its new files get. It can also belong to more **supplementary groups**. Lab `users-accounts-groups` is about groups.

UID 0 is special: the kernel skips its permission checks for a process with UID 0 (capabilities(7)). The account with UID 0 is called `root` by convention. But the power belongs to the number, not the name. That is what this lab's security scan found.

The rule is an old one. Traditional Unix sorts processes into just two kinds for permission checks: privileged ones, whose effective UID (the UID a process acts with) is 0, which "bypass all kernel permission checks", and unprivileged ones, which are checked against the file's owner, group and others ([capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html)). Nothing in that rule mentions a name, which is exactly why a second line with UID 0 is a second root.

### Three files hold the accounts

Every account on `srv1` is one line in plain text files under `/etc` (passwd(5), shadow(5), group(5)):

| File | One line per | Who may read it |
|---|---|---|
| `/etc/passwd` | account: name, UID, primary GID, comment, home, shell | everyone |
| `/etc/shadow` | account: the password hash and its aging dates | root and the `shadow` group |
| `/etc/group` | group: name, GID, members | everyone |

Each line is a list of fields separated by colons (`:`).

Programs don't open these files themselves. They ask the C library, the shared code every Linux program uses. The library in turn asks the **Name Service Switch (NSS)** where accounts are kept. NSS is a small settings file, `/etc/nsswitch.conf`, that lists the places to look in order. On `srv1` the only place is the files above.

Why a list and not just the files? Accounts may be kept in other places too, and the switch makes the search order a setting the administrator writes instead of one fixed in the library; the reading `users-reading-directory` tells where the switch came from. In this lesson's own reasoning, the cost is one more place to look when a name resolves oddly: the answer depends on that file's order.

`getent passwd alice` asks the same way programs do. So it also finds accounts kept somewhere else, such as a directory server (the reading `users-reading-directory`).

### Why the hash lives in its own file

A password hash is the scrambled form of a password; lab `users-accounts-passwords` explains it. Early Unix kept it in the second field of `/etc/passwd`.

That was a problem. Every program needs to read `/etc/passwd` to turn UIDs into names. So anyone could copy every hash and try guesses at leisure on another computer. The fix, now universal on Linux, moved the hashes into `/etc/shadow`, which only root can read. An `x` in `/etc/passwd` now says "look in shadow".

### Regular and system accounts

People get **regular accounts**, numbered from 1000 up.

Services get **system accounts**. A web server, a database or a backup job runs as its own user, so a bug in it can reach only that user's files. A system account usually has no home. Its shell is `/usr/sbin/nologin`, which prints a message and exits, so nobody can log in as it.

On Debian, `/etc/login.defs` sets the number ranges. People get `UID_MIN 1000` to `UID_MAX 60000`. `useradd -r` picks a system UID below 1000, counting down from 999 (login.defs(5), useradd(8)).

## Part 1 — Three files, one account

### The idea

A colleague asks: "Who is alice? What is her number, where is her home, and has she got a password?" The answer is three lines in three files. Reading them is the first step of every account question.

### See it

`grep '^alice:'` prints every line that starts with `alice:`. The `^` means "at the start of the line", and the colon stops it matching a name like `alicia`. Given three files, `grep` puts each file's name in front of its match:

```bash on:srv1
grep '^alice:' /etc/passwd /etc/shadow /etc/group
```

```text
/etc/passwd:alice:x:1000:1000:Alice Ng:/home/alice:/bin/bash
/etc/shadow:alice:$y$j9T$3o0B...:20802:0:99999:7:::
/etc/group:alice:x:1000:
```

The `/etc/passwd` line has seven fields:

| # | Field | alice's value | Meaning |
|---|---|---|---|
| 1 | name | `alice` | the login name |
| 2 | password | `x` | "the hash is in /etc/shadow" |
| 3 | UID | `1000` | the number the kernel uses |
| 4 | GID | `1000` | the primary group |
| 5 | comment | `Alice Ng` | the person's name; man pages call it the General Electric Comprehensive Operating Supervisor (GECOS) field, after the old system it first held login details for |
| 6 | home | `/home/alice` | where her login starts |
| 7 | shell | `/bin/bash` | the program her login runs |

The `/etc/shadow` line has nine fields. This lab reads the first three:

- Field 1 is the name again.
- Field 2 is the hash. The `$y$` at its start names the hashing method, yescrypt, which Debian uses (`ENCRYPT_METHOD YESCRYPT` in `/etc/login.defs`). Openwall, which publishes yescrypt, lists it as the default on Debian 11 and later, Fedora 35 and later, and Ubuntu 22.04 and later, among others ([Openwall, yescrypt](https://www.openwall.com/yescrypt/)).
- Field 3 is the day of the last password change, counted in days since 1 January 1970. 20802 is 15 December 2026.

Lab `users-accounts-passwords` reads the rest.

The `/etc/group` line has four fields: the name, an `x`, the GID, and a comma-separated list of supplementary members (empty here). `alice` has a group of her own, named after her. Debian makes one for every new user (`USERGROUPS_ENAB yes`).

The card below shows how a name like `alice` appears in `ls -l` when the kernel only knows the number.

```show
title: "From a name to a number and back"
text: "Step through what the disk stores for /home/alice, how the names come back from /etc/passwd and /etc/group, and why a second UID 0 hides behind root."
simplifies: "Only the files source is drawn; on a host that also uses a directory server, NSS would ask it too (the reading users-reading-directory). Lines are trimmed to the fields used."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-accounts-passwd-shadow, a run on srv1 (Debian 13) on Dec 19"}
  - type: table
    refs: {"on disk (inode)": {owner no. (UID): "/etc/passwd", group no. (GID): "/etc/group"}}
tables:
  "on disk (inode)":
    columns: [path, owner no. (UID), group no. (GID)]
    rows: []
  "/etc/passwd":
    columns: [user no. (UID), name, home]
    rows: []
  "/etc/group":
    columns: [group no. (GID), name]
    rows: []
simulate:
  - caption: "The folder's record on disk, its inode, stores the owner and the group as numbers. stat prints them (%u %g), then the names it looked up (%U %G)."
    run:
      cmd: stat -c '%u %g %U %G' /home/alice
      out: "1000 1000 alice alice"
      hl: {"1000 1000": info}
    tables: {"on disk (inode)": {set: [["/home/alice", "1000", "1000"]]}}
  - caption: "To print a name, a program asks the system's lookup code (the C library) for user 1000. Its list of where to look, /etc/nsswitch.conf, says: the local files. getent asks the same way, and the line whose third field is 1000 is alice's."
    run:
      cmd: getent passwd 1000
      out: "alice:x:1000:1000:Alice Ng:/home/alice:/bin/bash"
      hl: {"alice:x:1000": ok}
    tables: {"/etc/passwd": {set: [["1000", alice, /home/alice]]}}
    mark: {"/etc/passwd": {"1000": ok}}
  - caption: "The group number goes through /etc/group the same way: 1000 is alice's own group."
    run:
      cmd: getent group 1000
      out: "alice:x:1000:"
      hl: {"alice:x:1000:": ok}
    tables: {"/etc/group": {set: [["1000", alice]]}}
    mark: {"/etc/group": {"1000": ok}}
  - caption: "Search by number, not by name: two lines have user number 0 (UID 0). The kernel can't tell root and toor apart."
    run:
      cmd: |-
        awk -F: '$3 == 0' /etc/passwd
      out: |
        root:x:0:0:root:/root:/bin/bash
        toor:x:0:0::/root:/bin/bash
      hl: {"toor:x:0:0": bad}
    tables: {"/etc/passwd": {set: [["0", root, /root]]}}
  - caption: "A file toor creates stores UID 0 and GID 0. ls -n prints the numbers; plain ls -l stops at the first line with UID 0 and prints root. The second root hides behind the first."
    run:
      cmd: su -s /bin/sh -c 'touch /tmp/bytoor' toor; ls -ln /tmp/bytoor; ls -l /tmp/bytoor
      out: |
        -rw-r--r-- 1 0 0 0 Dec 19 18:30 /tmp/bytoor
        -rw-r--r-- 1 root root 0 Dec 19 18:30 /tmp/bytoor
      hl: {"1 0 0 0": info, "root root": bad}
    tables: {"on disk (inode)": {set: [["/tmp/bytoor", "0", "0"]]}, "/etc/group": {set: [["0", root]]}}
    mark: {"/etc/passwd": {"0": bad}}
```

**Predict.** The scan says there is "more than one root". `root` is the name of UID 0. If a second line in `/etc/passwd` also has UID 0, what would `ls -l` show as the owner of a file that account creates?

**Task 1.** Find the account other than `root` whose UID is 0, and write its name into `/root/answers/uid0`.

Searching by name can't find it, because you don't know the name. So search by number. `awk` reads a file line by line:

- `-F:` splits each line at the colons, so `$3` is the third field, the UID.
- `'$3 == 0'` is a test. `awk` prints every line where the test is true.

Run the `awk` line:

```bash on:srv1
awk -F: '$3 == 0' /etc/passwd
```

Type your answer line yourself, your answer in place of `NAME`: `echo NAME > /root/answers/uid0`. `>` writes the output of `echo` into the file.

### What happened

```text
root:x:0:0:root:/root:/bin/bash
toor:x:0:0::/root:/bin/bash
```

Two lines came back, so two accounts have UID 0. The second, `toor`, is root spelled backwards. FreeBSD ships an account by that name, with UID 0, in its own default account file, where it is described as the "Bourne-again Superuser" (FreeBSD source, `etc/master.passwd`).

Whoever logs in as `toor` gets UID 0 and every power that comes with it. The kernel can't tell the two apart, because it only ever sees the number. Even the files `toor` creates would show `root` as their owner, since `ls` stops at the first line with UID 0.

That is why you check by number, not by name. On a healthy server, `awk -F: '$3 == 0'` prints one line: `root`'s.

```quiz
question: "Why does /etc/passwd say x in the password field?"
choices:
  - text: "The hash is kept in /etc/shadow, which only root can read"
    correct: true
    why: "Everyone has to read /etc/passwd to turn numbers into names, so the hash moved where others can't copy it."
  - text: "The account has no password"
    why: "An empty field would mean that; x means look in /etc/shadow."
  - text: "The account is locked"
    why: "Locking is shown in /etc/shadow, with a ! in front of the hash (the next lab, on passwords)."
```

## Part 2 — Adding accounts

### The idea

A new account is more than a line in `/etc/passwd`. It needs:

- a UID nobody else has,
- a group,
- a line in `/etc/shadow`,
- a home directory with the right owner and some starting files.

`useradd` does all of it in one step, so the files never disagree.

### How useradd builds an account

`useradd` takes its defaults from two files:

- `/etc/login.defs`: the UID range, whether to make a group per user, and the home's mode (its permissions).
- `/etc/default/useradd`: the default shell. On Debian 13 that is `/bin/sh`, so you ask for bash with `-s`.

The options this lab uses:

| Option | Effect |
|---|---|
| `-m` | make the home directory, copying `/etc/skel` into it |
| `-s SHELL` | the login shell (field 7) |
| `-c TEXT` | the comment (field 5) |
| `-r` | a system account: UID below 1000, no home unless `-m` |
| `-d DIR`, `-M` | the home's path; don't create it |

`/etc/skel` is the skeleton folder: whatever the administrator puts there is copied into every new home. On `srv1` it holds the usual `.bashrc` and `.profile`, plus a `README.office` the office added. `usermod` takes most of the same options to change an account that already exists.

A person's UID is the next number above every existing account in the people's range (useradd(8)). On `srv1`, alice, bob, erin and dave already have 1000 to 1003.

```show
title: "What useradd -m carol writes"
text: "Step through useradd making one account: the rules it reads, one line in each of the three files, and a home copied from /etc/skel."
simplifies: "useradd also locks the files while it works and writes /etc/gshadow and /etc/subuid; those are left out. The lines are split into their fields."
scene:
  - type: table
  - type: tree
    nodes:
      - {id: skel, label: /etc/skel/}
      - {id: s1, parent: skel, label: .bash_logout}
      - {id: s2, parent: skel, label: .bashrc}
      - {id: s3, parent: skel, label: .profile}
      - {id: s4, parent: skel, label: README.office}
      - {id: home, label: /home/carol/, hidden: true}
      - {id: h1, parent: home, label: .bash_logout, hidden: true}
      - {id: h2, parent: home, label: .bashrc, hidden: true}
      - {id: h3, parent: home, label: .profile, hidden: true}
      - {id: h4, parent: home, label: README.office, hidden: true}
tables:
  "/etc/login.defs":
    columns: [setting, value]
    rows: []
  "carol's lines":
    columns: [file, name, numbers, other fields]
    rows: []
simulate:
  - caption: "useradd reads its rules from /etc/login.defs: people get user numbers (UIDs) from 1000 up, each with a group of their own, and a home only they may open."
    tables: {"/etc/login.defs": {set: [[UID_MIN, "1000"], [USERGROUPS_ENAB, "yes"], [HOME_MODE, "0700"]]}}
  - caption: "First the group. Group numbers (GIDs) 1004 and 1005 already belong to projects and helpdesk, so carol's own group gets 1006."
    tables: {"carol's lines": {set: [[/etc/group, carol, "group no. 1006 (GID)", "no members"]]}}
    mark: {"carol's lines": {/etc/group: ok}}
  - caption: "Then the account. alice, bob, erin and dave have 1000 to 1003, so carol gets user number 1004. User and group numbers are counted apart, so the two numbers differ."
    tables: {"carol's lines": {set: [[/etc/passwd, carol, "user 1004, group 1006", "Carol Diaz, /home/carol, bash"]]}}
    mark: {"carol's lines": {/etc/passwd: ok}}
  - caption: "Then the shadow line: today's day number as the last change, and ! where the hashed password goes. No password is set, so she can't log in yet."
    tables: {"carol's lines": {set: [[/etc/shadow, carol, "last change: day 20806", "no password yet (!)"]]}}
    mark: {"carol's lines": {/etc/shadow: warn}}
  - caption: "With -m it makes /home/carol with HOME_MODE 0700 and copies every file of /etc/skel into it, each given to carol."
    add: [home, h1, h2, h3, h4]
    mark: {home: {text: "carol, drwx------", tone: ok}, h4: {text: carol, tone: ok}}
```

**Predict.** `useradd -r` makes a system account. Without `-s`, which shell will it get on Debian 13, and could someone log in with it?

**Task 2.** Make Carol's account: the login `carol`, the comment `Carol Diaz`, bash, and a home made from `/etc/skel`. Then look at what you made:

```bash on:srv1
useradd -m -s /bin/bash -c "Carol Diaz" carol
getent passwd carol
ls -la /home/carol
```

- `-m` makes `/home/carol` from `/etc/skel`; `-s /bin/bash` sets her shell; `-c "Carol Diaz"` sets the comment. The quotes keep the space inside one argument. The last word, `carol`, is the login name.
- `getent passwd carol` prints her new `/etc/passwd` line.
- `ls -la` lists the home, including the files whose names start with a dot. The first line, for `.`, is the home folder itself.

**Task 3.** Make a system account `backupd` for the backup job. It gets no home under `/home` and a shell that refuses logins:

```bash on:srv1
useradd -r -s /usr/sbin/nologin -d /nonexistent -M backupd
getent passwd backupd
su -s /bin/sh -c id backupd
```

- `-r` asks for a system account, with a UID below 1000.
- `-s /usr/sbin/nologin` gives it the shell that refuses logins.
- `-d /nonexistent` writes that path as its home in field 6; `-M` says don't create it.
- `su -s /bin/sh -c id backupd` tests the account. `su` (substitute user) runs a command as another user. `-s /bin/sh` overrides the account's shell for this one run, and `-c id` is the command: `id` prints the UID and groups it runs with.

### What happened

`carol` got UID 1004, the next number after dave's 1003. Her home has the mode `drwx------`: only she may look in, because Debian sets `HOME_MODE 0700`. The three files from `/etc/skel` are there, owned by carol.

`backupd` got 995 (measured on the current image). `useradd -r` counts down from 999 and takes the first number no account or group uses: 999 to 996 are already taken by the image's own system accounts and groups (`dnsmasq`, `systemd-network`, `messagebus`, `systemd-resolve`, and the group `systemd-journal`). A different image can give a different number, which is why the check doesn't look for one. `/nonexistent` is the Debian convention for "no home": the name is chosen never to exist (`NONEXISTENT /nonexistent` in `/etc/login.defs`).

The last command shows why a system account still works for a service. Root may tell `su` to use another shell, so `id` ran as `backupd`; a service started by root (or by systemd) runs as that account the same way. A login that uses the account's own shell gets `This account is currently not available.` from `nologin`.

Without `-s`, `useradd -r` would have given `/bin/sh`, a working shell. That is exactly what a service account should not have.

```quiz
question: "Why does a backup job get an account of its own instead of running as root?"
choices:
  - text: "A bug or break-in in the job can only reach what that account may touch"
    correct: true
    why: "Running each service as its own user is least privilege: the kernel limits it by its UID."
  - text: "Accounts below 1000 run faster"
    why: "The number only places it in a range; the kernel treats all UIDs except 0 the same way."
  - text: "Only system accounts may run without a password"
    why: "Any account can be used without a password by root (su, sudo, systemd's User=)."
```

## Part 3 — Removing accounts

### The idea

When someone leaves, their account must go. An account nobody uses is a way in that nobody watches. But their files may still matter, and a careless removal can take other people's files with it.

### How userdel decides

- `userdel NAME` removes the account's lines from the files.
- `-r` also removes the home directory and the mail spool, the file where mail for the account waits.
- `-f` (force) skips a safety check.

The safety check comes first. `userdel` looks for any process running with the account's UID, and refuses if it finds one (exit code 8, userdel(8)). Removing a user who is still logged in would leave processes owned by a number with no name.

`toor` is a special case, because it shares its UID with root. The card shows what that does to the check.

```show
title: "userdel toor meets process 1"
text: "Step through userdel's safety check on an account that shares UID 0, and what -f does."
simplifies: "Only the in-use check is shown; the rest of what userdel does is in userdel(8)."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-accounts-passwd-shadow Task 4, a run on srv1 (Debian 13) on Dec 19"}
simulate:
  - caption: "toor's third field, the user number (UID), is 0: the same number as root."
    run:
      cmd: |-
        awk -F: '$3 == 0' /etc/passwd
      out: |
        root:x:0:0:root:/root:/bin/bash
        toor:x:0:0::/root:/bin/bash
      hl: {"toor:x:0:0": warn}
  - caption: "systemd, process 1 (PID 1), runs as root, which is user number 0. So a process with toor's number is always running."
    run:
      cmd: ps -o pid,uid,user,comm -p 1
      out: |
            PID   UID USER     COMMAND
              1     0 root     systemd
      hl: {"1     0 root": info}
  - caption: "userdel checks for any running process with the account's user number before it removes anything. It finds process 1, refuses, and exits with code 8: nothing is written."
    run:
      cmd: userdel toor; echo exit=$?
      out: |
        userdel: user toor is currently used by process 1
        exit=8
      hl: {"currently used by process 1": bad, "exit=8": bad}
  - caption: "-f (force) skips the check: userdel prints the same warning but goes on, and exits 0. It finds the lines to delete by name, so only toor's go."
    run:
      cmd: userdel -f toor; echo exit=$?
      out: |
        userdel: user toor is currently used by process 1
        exit=0
      hl: {"exit=0": ok}
  - caption: "No toor line is left in either file. root's line, with the same number, is untouched. With -r it would also have removed /root, root's home too."
    run:
      cmd: grep -c '^toor:' /etc/passwd /etc/shadow
      out: |
        /etc/passwd:0
        /etc/shadow:0
      hl: {"/etc/passwd:0": ok, "/etc/shadow:0": ok}
```

**Predict.** `toor`'s home in `/etc/passwd` is `/root`. What would `userdel -r -f toor` remove besides toor's two lines?

**Task 4.** Remove Erin's account with her home directory. Then remove `toor` without touching its home. The plain `userdel toor` is expected to be refused; the line after it forces it:

```bash on:srv1
userdel -r erin
userdel toor
userdel -f toor
grep -c '^toor:' /etc/passwd /etc/shadow
ls /root /home
```

- `grep -c` counts the matching lines in each file instead of printing them. `0` for both files means toor is gone.
- `ls /root /home` lists both folders, so you can see that `/root` still has its contents and `/home` has no `erin`.

### What happened

`userdel -r erin` removed:

- her lines from `/etc/passwd`, `/etc/shadow` and `/etc/group`;
- her group `erin`, which was hers alone (`USERGROUPS_ENAB yes` tells userdel to remove such a group);
- her home, `/home/erin`.

It also prints `userdel: erin mail spool (/var/mail/erin) not found` (measured). That is a warning, not an error: erin never got mail, so there was no spool file to remove.

If her files had mattered, you would have saved them first, with `tar` (series lab `shell-environment-archives`) or by handing them to her manager with `chown -R`.

`userdel toor` printed `user toor is currently used by process 1` and changed nothing. Its check is by number, and UID 0 always has processes.

`userdel -f toor` forced it. Only toor's lines went, because `userdel` finds the lines to delete by name. Had you added `-r`, it would also have removed toor's home, `/root`, which is root's home too.

When you find an unexpected account, also look for what it may have left behind. `find / -xdev -user NAME` lists files owned by it; for UID 0 that is everything root owns, so it can't tell them apart. The logs may show how it got there (the Linux logs module).

```quiz
question: "A user left last month. Which is the safest order?"
choices:
  - text: "Check their files and running processes, keep what is needed, then userdel -r"
    correct: true
    why: "-r removes the home for good, so anything worth keeping must be copied or handed over first."
  - text: "userdel -r -f at once, to be sure"
    why: "-f skips the check that warns about running processes and, with -r, can remove a shared home."
  - text: "Delete their line from /etc/passwd with an editor"
    why: "That leaves the shadow and group lines and the home behind, and the files disagree; userdel keeps them consistent."
```

## Summary

- Every account is one line in each of two files: the account file, which everyone may read, and the shadow file, which holds the password hash and is closed to regular users. Groups have a file of their own.
- The kernel works with the UID, never the name. You searched by number, not by name, and found a second account with UID 0.
- Programs ask the Name Service Switch where accounts are kept, and getent asks the same way.
- You made Carol's account with useradd, which wrote matching lines in all the files and copied the skeleton folder into her home.
- You made a system account for the backup job, with a UID below 1000, no home and a shell that refuses logins.
- userdel refuses to remove an account while a process runs with its UID. The check is by number, so toor looked busy because of root's processes.
- Forcing a removal skips that check, and adding the option that removes the home would have deleted root's home along with toor.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| User identifier (UID) | The number the kernel uses for a user | A user is a number |
| Group identifier (GID) | The number the kernel uses for a group | A user is a number |
| Primary group | The group an account's new files get | A user is a number |
| Name Service Switch (NSS) | The list of places the C library looks accounts up, in order | Three files hold the accounts |
| Shadow file | The file that keeps the hashes and aging dates away from regular users | Why the hash lives in its own file |
| Regular account | An account for a person, numbered from 1000 up | Regular and system accounts |
| System account | An account for a service, numbered below 1000 on Debian | Regular and system accounts |
| Comment (GECOS) field | The field that holds the person's name | Part 1 |
| Skeleton folder | The folder whose files are copied into every new home | Part 2 |
| Mail spool | The file where mail for an account waits | Part 3 |

## Verify

```console
labctl check users-accounts-passwd-shadow
```

The **Checks** panel runs the same checks.

## Security lens

- An extra UID 0 account is a classic backdoor, because the name `root` is only a label. Notice it: `awk -F: '$3 == 0' /etc/passwd` should print one line.
- A service account with a real shell can be logged into if its password or keys ever leak.
  - Notice it: `awk -F: '$3 < 1000 && $7 !~ /nologin|false|sync/' /etc/passwd`. It prints every account below 1000 whose shell isn't one of those. `root` (UID 0, `/bin/bash`) is always among them; look at every other line.
  - Stop it: `-s /usr/sbin/nologin` at creation, or `usermod -s` later.
- Accounts of people who left are logins nobody watches. Compare the accounts with UID 1000 and above against the staff list regularly. Remove the rest, or lock them (lab `users-accounts-passwords`).
- `/etc/shadow` must stay readable by root and `shadow` only: `ls -l /etc/shadow` shows `-rw-r-----`. A copy in a backup is a copy of every hash.

## Further consideration

1. A file still shows `1002` as its owner after you removed erin, a number with no name. What happens if you later make a new account that gets UID 1002?
2. Debian makes a group per user. What problem does that solve, compared with putting every person in one `users` group?

## Reference

- [passwd(5)](https://man7.org/linux/man-pages/man5/passwd.5.html): the seven fields of /etc/passwd (Concepts, Part 1)
- [shadow(5)](https://man7.org/linux/man-pages/man5/shadow.5.html): the nine fields of /etc/shadow, the hash and the change date in days since 1970 (Part 1)
- [group(5)](https://man7.org/linux/man-pages/man5/group.5.html): the four fields of /etc/group (Part 1)
- [crypt(5)](https://man7.org/linux/man-pages/man5/crypt.5.html): the `$y$` prefix for yescrypt and the other hash methods (Part 1)
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): UID 0 bypasses the kernel's permission checks, and traditional Unix's two kinds of process (Concepts)
- [nsswitch.conf(5)](https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html) and [getent(1)](https://man7.org/linux/man-pages/man1/getent.1.html): how programs look accounts up (Concepts, Part 1 card)
- [GNU C Library manual, Name Service Switch](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html): the search order once fixed in the C library, now a setting the administrator writes (Concepts)
- [Linux Shadow Password HOWTO](https://github.com/shadow-maint/shadow/blob/master/doc/HOWTO), M. H. Jackson, v1.3, 3 April 1996 (in the shadow-utils sources): most distributions of the time without the Shadow Suite, the unclear copyright, Marek Michalkiewicz's BSD-style license, the original suite by Julianne F. Haugh (sections 2 and 3.1) (Introduction)
- [shadow-utils README](https://github.com/shadow-maint/shadow/blob/master/README.md): the programs the package maintains today (Introduction)
- [Openwall, yescrypt](https://www.openwall.com/yescrypt/): the distributions where yescrypt is the default (Part 1)
- [login.defs(5)](https://manpages.debian.org/trixie/login.defs/login.defs.5.en.html): `UID_MIN`, `UID_MAX`, `SYS_UID_MAX`, `USERGROUPS_ENAB`, `HOME_MODE`, `ENCRYPT_METHOD` and `NONEXISTENT`, read from srv1's file (Concepts, Part 2)
- [useradd(8)](https://manpages.debian.org/trixie/passwd/useradd.8.en.html), [usermod(8)](https://manpages.debian.org/trixie/passwd/usermod.8.en.html) and [userdel(8)](https://manpages.debian.org/trixie/passwd/userdel.8.en.html): the options used, `/etc/skel`, how the next UID is chosen, the system UID range and userdel's in-use check and exit code 8 (Parts 2 and 3)
- [su(1)](https://man7.org/linux/man-pages/man1/su.1.html): `-s` and `-c`, running one command as another user (Part 2)
- [nologin(8)](https://man7.org/linux/man-pages/man8/nologin.8.html): the shell that refuses a login politely (Part 2)
- [FreeBSD source, etc/master.passwd](https://cgit.freebsd.org/src/plain/etc/master.passwd): FreeBSD's default `toor` line, UID 0 (Part 1)
