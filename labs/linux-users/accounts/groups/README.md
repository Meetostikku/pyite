# Primary and supplementary groups

## Introduction

**What it is, and the problem it solves.** A team needs to share files, and listing each person on each file doesn't scale. A **group** is a named set of users: put the team in a group, give the files to that group, and everyone in it gets the group's access. Each person has one primary group, which their new files get, and may be in more supplementary groups, which count in every permission check.

**Where it came from.** Groups are older than Linux. The primer `users-primer` tells how early Unix gave every user a number and every file nine permission bits. Dennis Ritchie and Ken Thompson's 1978 description of the system gives each file nine permission bits: read, write and execute for the owner, "for other members of his group", and for everyone else ([Ritchie and Thompson, 1978, section 3.5](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html)).

**Where this lab fits.** This is the fourth lab of the series `users-accounts`. It works on the accounts of `users-accounts-passwd-shadow` and `users-accounts-passwords`, and `users-accounts-sudo` comes next. The series `users-permissions`, starting with `users-permissions-modes`, then uses these groups on files and folders.

## Before you start

- `users-accounts-passwords`: Carol's first password, which she must change at her first login. This lab works on the accounts the earlier labs of this series made, so do them in order. The password policy from the lockout lab is in force here too.

## Scenario

The finance team, Alice and Carol, needs the folder `/srv/finance`, which today only root can use. Carol will run the team's membership herself, starting with Dave, who joins the team this week.

In this lab you:

- make the group and give it the folder;
- add people to it without taking them out of the groups they already have;
- hand the group to Carol to manage;
- see which group a new file gets.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

**What's real here.** `srv1` is a container running the real Debian 13 account tools, and the permission checks you meet are made by a real Linux kernel: that of the lab's virtual machine (VM), which the container shares. People's logins are played from root's terminal with `su - NAME`, which starts a login shell for that person and runs the same account checks a real login does.

## Concepts for this lab

### Why groups exist

Every file names three kinds of people: its owner, its group, and everyone else (others). `ls -l` shows three letters for each, such as `rwx` for read, write and execute. Lab `users-permissions-modes` reads them in full.

A group is how you give a team access to a file without giving it to everyone. Put the team in a group, and give the file to that group.

Groups go back to early Unix (see Introduction). Their trade-off, in this lesson's own reasoning rather than a source's: a file names one group, so every new combination of people needs a group of its own.

### Primary and supplementary

A group has a number, its **group identifier (GID)**. Every process carries a list of GIDs, and every account starts with two kinds of group (credentials(7)):

| Kind | Where it is set | What it does | alice's |
|---|---|---|---|
| **primary** group | field 4 of `/etc/passwd` | the group new files get; one only | `alice` (GID 1000) |
| **supplementary** groups | the member list, field 4 of `/etc/group` | extra groups for permission checks; up to 65536 | `projects` (GID 1004) |

`id` with no name prints both for your current shell: `gid=` is the primary group, and `groups=` the full list. `id alice` looks the account up in the files instead, so it shows what her *next* login will get.

The limit of 65536 was once much lower. Other systems a request travels through may still carry fewer, which is the question at the end of this lab.

<details class="deeper"><summary>Going deeper: how many groups</summary>

The limit was once much lower. Before Linux 2.6.4 a process could be in at most 32 supplementary groups; since Linux 2.6.4 it may be in up to 65536 ([credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html)).

</details>

### Why every user gets a private group

On Debian, adduser by default gives each new non-system user a group of their own ([adduser.conf(5)](https://manpages.debian.org/trixie/adduser/adduser.conf.5.en.html), USERGROUPS).

Red Hat explained the reasoning for the same **user private group** scheme in its Red Hat Linux 9 Reference Guide. The **umask** is the setting that takes permissions away from new files, and its traditional value of 022 keeps a user's group from changing them. With a private group, that "group protection" is not needed, because the group holds only one person.

So the default can let the group write. A shared team folder can carry the **setgid** bit, which gives its new files the folder's group (this module's lab on the umask and the special bits explains both). Files made there are then open to the whole team, with no permission changes for each new file ([Red Hat Linux 9 Reference Guide, 6.4 User Private Groups](https://mirror.apps.cam.ac.uk/pub/doc/redhat/redhat9/rhl-rg-en-9/s1-users-groups-private-groups.html)). The cost, in this lesson's own words, is one extra group per person in the group file.

### When a membership takes effect

Groups are copied into a process when it starts. A login reads `/etc/group` once and puts the list into the shell. Every program the shell starts inherits that list (initgroups(3)).

So adding alice to a group later changes the file, not the shells she already has open. She gets the new group at her next login.

`newgrp finance` is the shortcut. It starts a new shell whose primary group is `finance`. It works if you are a member, or if you know the group's password (newgrp(1)).

### Group administrators and /etc/gshadow

`/etc/gshadow` is to `/etc/group` what `/etc/shadow` is to `/etc/passwd`. Only root may read it. It has one line per group, with four fields (gshadow(5)):

1. the group's name;
2. a group password, usually `!` for "none";
3. the group's **administrators**;
4. the members.

An administrator may add and remove the group's members with `gpasswd`, without being root (gpasswd(1)).

## Part 1 — A group for a team

### The idea

The folder `/srv/finance` has the mode `drwxrwx---` and belongs to `root:root` (owner `root`, group `root`). The owner and the group may do anything; others may do nothing. Today only root is in that group.

Give the folder to a new group, `finance`, and whoever is in `finance` can use it.

### See it

Look at alice's groups, three lines of `/etc/group`, and the folder. `grep -E '^(alice|projects|helpdesk):'` prints the lines that start with any one of the three names followed by a colon. `ls -ld` lists the folder itself rather than what's in it:

```bash on:srv1
id alice
grep -E '^(alice|projects|helpdesk):' /etc/group
ls -ld /srv/finance
```

```text
uid=1000(alice) gid=1000(alice) groups=1000(alice),1004(projects)
alice:x:1000:
projects:x:1004:alice
helpdesk:x:1005:dave
drwxrwx--- 2 root root 4096 Dec 15 16:32 /srv/finance
```

alice's primary group is `alice`, 1000. Its member list in `/etc/group` is empty. That's not a mistake: membership in a primary group comes from `/etc/passwd`, so it isn't repeated in `/etc/group`. Her supplementary group `projects` lists her by name.

In the `ls -ld` line, `d` means a directory, `rwxrwx---` is the mode, and `root root` are the owner and the group.

```show
title: "How the kernel uses the group on a folder"
text: "Step through alice opening /srv/finance before and after the folder is given to a group she is in."
simplifies: "The full order of the check (owner, then group, then others) is lab users-permissions-modes; only the group step is drawn."
stage:
  nodes:
    alice: {at: [60, 130], icon: "🧑", label: "alice's shell"}
    kernel: {at: [280, 130], kind: server, label: "kernel"}
    dir: {at: [500, 130], icon: "📁", label: "/srv/finance"}
  links:
    - alice-kernel
    - kernel-dir
tables:
  "the check":
    columns: [question, answer]
    rows: []
simulate:
  - caption: "alice asks to enter /srv/finance. Her shell carries her groups: alice and projects."
    send: [{from: alice, to: kernel, label: "cd /srv/finance", color: "#1c7ed6"}]
    tables: {"the check": {set: [["alice's groups", "alice, projects"]]}}
  - caption: "The folder belongs to group root, mode rwxrwx---. alice is not the owner and root is not one of her groups, so she counts as others: ---."
    send: [{from: dir, to: kernel, label: "root:root rwxrwx---", color: "#1c7ed6"}]
    ports: {kernel:alice: {text: "Permission denied", tone: bad}}
  - caption: "Give the folder to finance and put alice in finance (Part 2). Now one of her groups matches, and she gets the group's rwx."
    tables: {"the check": {set: [["alice's groups", "alice, projects, finance"], ["folder's group", finance]]}}
    ports: {kernel:alice: {text: "allowed", tone: ok}}
```

**Predict.** `groupadd` gives a new group the smallest number that is at least 1000 and higher than every group already there (groupadd(8)). The highest group number in use is carol's own group, 1006. Which number will `finance` get?

**Task 1.** Make the group `finance` and give `/srv/finance` to it. `chgrp` (change group) sets a file's group:

```bash on:srv1
groupadd finance
chgrp finance /srv/finance
getent group finance
ls -ld /srv/finance
```

### What happened

```text
finance:x:1007:
drwxrwx--- 2 root finance 4096 Dec 15 16:32 /srv/finance
```

`groupadd` took 1007, one above carol's group, 1006. It doesn't go back to fill a gap: erin's group, 1002, was removed in lab `users-accounts-passwd-shadow`, and that number stays unused.

`chgrp` changed only the folder's group. Root keeps ownership and the owner's letters. The middle three letters, `rwx`, now belong to `finance`.

The group has no members yet, so for now nothing has changed for anyone but root. Part 2 adds them.

```quiz
question: "/etc/group shows alice:x:1000: with nothing after the last colon. Is alice in her own group?"
choices:
  - text: "Yes: it is her primary group, set in field 4 of /etc/passwd"
    correct: true
    why: "A primary group's members come from /etc/passwd; /etc/group lists supplementary members only."
  - text: "No: the group has no members"
    why: "The list in /etc/group is for supplementary members; the primary group is in /etc/passwd."
  - text: "Only after she runs newgrp alice"
    why: "Every login starts in the primary group without any command."
```

## Part 2 — Adding members without removing others

### The idea

`usermod -G` sets a user's supplementary groups. It means *set*, not *add*: the list you give replaces the old one. Forgetting `-a` (append) is a classic way to lock someone out of everything they had.

### How usermod rewrites /etc/group

- `usermod -G finance alice` removes alice from every group's member list, then adds her to `finance`.
- `usermod -aG finance alice` only adds her to `finance` (usermod(8)).

```show
title: "usermod -G against usermod -aG"
text: "Step through Task 2 on alice, who starts with projects as her only supplementary group."
simplifies: "usermod prints nothing on success, so its steps show no output; it rewrites /etc/group and /etc/gshadow together."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-accounts-groups Part 1 and Task 2 on srv1, Debian 13"}
simulate:
  - caption: "Before: alice's main group (primary, gid=) is alice, and projects is her one extra group (supplementary, groups=)."
    run:
      cmd: id alice
      out: "uid=1000(alice) gid=1000(alice) groups=1000(alice),1004(projects)"
      hl: {"1004(projects)": info}
  - caption: "usermod -G sets the whole list of extra groups. Without -a (append), the list given replaces the old one."
    run:
      cmd: usermod -G finance alice
  - caption: "projects is gone: alice is in finance only. Any folder projects opened for her is now shut."
    run:
      cmd: id alice
      out: "uid=1000(alice) gid=1000(alice) groups=1000(alice),1007(finance)"
      hl: {"groups=1000(alice),1007(finance)": bad}
  - caption: "-a appends: projects comes back next to finance. carol is added the safe way from the start."
    run:
      cmd: usermod -aG projects alice; usermod -aG finance carol
  - caption: "alice is in both groups again, and carol has finance beside her own group."
    run:
      cmd: id alice; id carol
      out: |
        uid=1000(alice) gid=1000(alice) groups=1000(alice),1004(projects),1007(finance)
        uid=1004(carol) gid=1006(carol) groups=1006(carol),1007(finance)
      hl: {"1004(projects),1007(finance)": ok, "1006(carol),1007(finance)": ok}
```

**Predict.** After `usermod -G finance alice`, which groups will `id alice` list?

**Task 2.** Add alice and carol to `finance`. Try the command without `-a` on alice first, to see what it does, then repair her list:

```bash on:srv1
usermod -G finance alice
id alice
usermod -aG projects alice
usermod -aG finance carol
id alice
id carol
```

### What happened

```text
uid=1000(alice) gid=1000(alice) groups=1000(alice),1007(finance)
uid=1000(alice) gid=1000(alice) groups=1000(alice),1004(projects),1007(finance)
uid=1004(carol) gid=1006(carol) groups=1006(carol),1007(finance)
```

The first line is the mistake: without `-a`, alice lost `projects`. On a real server, any folder that group opened for her would now be shut. The second line is the repair: `-aG projects` put it back next to `finance`. The third is carol, added the safe way.

Notice that carol's user identifier (UID), 1004, and her GID, 1006, differ. UIDs and GIDs are counted separately, and the groups `projects` and `helpdesk` already had 1004 and 1005. Nothing requires them to match.

```quiz
question: "A user is in two supplementary groups. You run usermod -G with one other group's name. What happens to the two groups?"
choices:
  - text: "The user leaves both: the new group becomes their only supplementary group"
    correct: true
    why: "-G without -a sets the whole list, so the other groups are removed."
  - text: "The user keeps both and gains the new one"
    why: "That is -aG; plain -G replaces the list."
  - text: "The new group becomes their primary group"
    why: "The primary group is set with -g, lowercase."
```

## Part 3 — Letting the team run its group

### The idea

Asking root every time someone joins or leaves the team is slow, and spends root's attention on a routine job. A group administrator may change the member list of that one group, and nothing else.

### How gpasswd decides who may change a group

`gpasswd` has to write `/etc/gshadow`, which only root may change. So it is **setuid root**: whoever starts it, it runs with root's power (lab `users-permissions-umask-special` explains the setuid bit). Before it writes, it checks who really started it.

```show
title: "gpasswd -a dave finance, by carol and by dave"
text: "Step through the same command run by an administrator and by a member who isn't one."
simplifies: "gpasswd also locks the files while it writes; that step is left out."
stage:
  nodes:
    carol: {at: [60, 60], icon: "🧑", label: "carol"}
    dave: {at: [60, 210], icon: "🧑", label: "dave"}
    gpasswd: {at: [280, 130], kind: server, label: "gpasswd (setuid root)"}
    gshadow: {at: [500, 130], icon: "📄", label: "/etc/gshadow"}
  links:
    - carol-gpasswd
    - dave-gpasswd
    - gpasswd-gshadow
tables:
  "finance in gshadow":
    columns: [field, value]
    rows:
      - [administrators, carol]
      - [members, "alice, carol"]
simulate:
  - caption: "gpasswd runs as root whoever starts it, because it is setuid root, but it remembers who really started it."
    send: [{from: carol, to: gpasswd, label: "-a dave finance", color: "#1c7ed6"}]
  - caption: "It reads finance's administrators from /etc/gshadow. carol is one, so it adds dave to both files."
    send: [{from: gpasswd, to: gshadow, label: "add dave", color: "#2b8a3e"}]
    tables: {"finance in gshadow": {set: [[members, "alice, carol, dave"]]}}
  - caption: "dave tries to add bob. He is neither root nor an administrator of finance: Permission denied, and nothing is written."
    send: [{from: dave, to: gpasswd, label: "-a bob finance", color: "#e8590c"}]
    ports: {gpasswd:dave: {text: "Permission denied", tone: bad}}
```

**Predict.** carol's shadow field 3 is 0 since lab `users-accounts-passwords`. Root needs no password for `su`. Will `su - carol` still stop to ask her for something?

**Task 3.** Make carol the administrator of `finance`. Then log in as Carol and add Dave yourself.

- `gpasswd -A carol finance` sets finance's administrators (`-A`) to carol. Only root may do this.
- `getent gshadow finance` prints finance's `/etc/gshadow` line.
- `su - carol` starts a login shell as carol; the `-` makes it a full login, like hers would be.
- `gpasswd -a dave finance`, run as carol, adds (`-a`) dave to the group.
- `exit` leaves carol's shell and brings you back to root.

Run the lines one at a time, and read what each one prints before the next. If anything asks for Carol's password, her current one is `Carol-2026`, the one you set. For a new one, the office policy from `users-accounts-lockout` applies: at least 12 characters of 3 kinds, such as `Lantern-moss-42`.

```bash on:srv1
gpasswd -A carol finance
getent gshadow finance
su - carol
```

Then, in Carol's shell, once any prompt is answered:

```bash on:srv1
gpasswd -a dave finance
exit
getent group finance
```

### What happened

```text
finance:!:carol:alice,carol
You are required to change your password immediately (administrator enforced).
Current password:
New password:
Retype new password:
Adding user dave to group finance
finance:x:1007:alice,carol,dave
```

The first line is finance's `/etc/gshadow` line: the group name, `!` (no group password), the administrators (`carol`), the members (`alice,carol`).

Then `su - carol` stopped. Root needs no password for `su`, but the account check still ran. **Pluggable Authentication Modules (PAM)**, the library every login uses to check accounts, makes that check. PAM saw a 0 in field 3 of carol's shadow line, and made her choose a new password before she got a shell: the forced change you set up in lab `users-accounts-passwords`.

Once in, carol ran `gpasswd` as herself. `gpasswd` is setuid root (`-rwsr-xr-x`; the `s` is the setuid bit), so it may rewrite `/etc/gshadow`. Before it writes, it checks that the person who started it is root or a listed administrator. carol is, so dave was added. Dave himself, who is not, would get `gpasswd: Permission denied.`

The last line shows the result in `/etc/group`: finance now has three members.

```quiz
question: "carol is the administrator of finance but not root. What can she do with gpasswd?"
choices:
  - text: "Add and remove members of finance"
    correct: true
    why: "gpasswd lets a group's administrators change that group's members."
  - text: "Add members to any group"
    why: "Her rights come from finance's line in /etc/gshadow; other groups don't list her."
  - text: "Make other users administrators of finance"
    why: "Only root may set administrators with gpasswd -A."
```

## Part 4 — Which group a new file gets

### The idea

Alice is in `finance` now, so she can write in `/srv/finance`. But a file she makes there gets her *primary* group, `alice`, not the folder's group. The rest of the team then gets only the letters for others on it, so they can't change it.

### See it

```show
title: "Which group a new file gets"
text: "Step through alice making two files in /srv/finance: once from her login shell, once after newgrp finance."
simplifies: "Only the shell's primary group and the file's group are drawn; the folder's own setgid bit, which changes this rule, comes in lab users-permissions-umask-special."
scene: {type: table, from: "users-accounts-groups Task 4 on srv1 (id, ls -l), Debian 13"}
tables:
  "alice's shells":
    columns: [shell, "main group (primary, gid=)", "all groups (groups=)"]
    rows: []
  "/srv/finance":
    columns: [file, owner, group, mode]
    rows: []
simulate:
  - caption: "su - alice: a fresh login shell. Its main group (primary) is alice, 1000; finance is only an extra group (supplementary)."
    tables: {"alice's shells": {set: [["su - alice", "1000 alice", "alice, projects, finance"]]}}
    mark: {"alice's shells": {"su - alice": {"main group (primary, gid=)": info}}}
  - caption: "She makes try.txt. The kernel gives a new file the main group of the process that makes it, not the folder's group: alice."
    tables: {"/srv/finance": {set: [["try.txt", alice, alice, "-rw-rw-r--"]]}}
    mark: {"/srv/finance": {"try.txt": {group: warn}}}
  - caption: "newgrp finance starts a shell inside the first one, with finance (1007) as its main group. It asked for no password: alice is a member."
    tables: {"alice's shells": {set: [["newgrp finance", "1007 finance", "finance, alice, projects"]]}}
    mark: {"alice's shells": {"newgrp finance": {"main group (primary, gid=)": ok}}}
  - caption: "q1-report.txt, made from that shell, belongs to finance. The two files differ only in their group, so only the second is the team's."
    tables: {"/srv/finance": {set: [["q1-report.txt", alice, finance, "-rw-rw-r--"]]}}
    mark: {"/srv/finance": {"q1-report.txt": {group: ok}}}
```

**Predict.** Suppose Alice had a shell open since before Task 2. Will `id` in that shell list `finance`?

**Task 4.** Log in as Alice and make a file from her login shell. Then make `q1-report.txt` from a shell whose primary group is `finance`, and compare:

- `su - alice` starts a fresh login shell for alice.
- `id` with no name shows the groups of the shell you are in.
- `touch FILE` makes an empty file.
- `newgrp finance` starts a second shell, inside the first, with `finance` as its primary group.
- `ls -l` lists the folder with each file's owner and group.
- The first `exit` leaves the `newgrp` shell; the second leaves alice's login shell.

```bash on:srv1
su - alice
id
touch /srv/finance/try.txt
newgrp finance
id
touch /srv/finance/q1-report.txt
ls -l /srv/finance
exit
exit
```

### What happened

```text
uid=1000(alice) gid=1000(alice) groups=1000(alice),1004(projects),1007(finance)
uid=1000(alice) gid=1007(finance) groups=1007(finance),1000(alice),1004(projects)
-rw-rw-r-- 1 alice finance 0 Dec 15 16:33 q1-report.txt
-rw-rw-r-- 1 alice alice   0 Dec 15 16:33 try.txt
```

The first `id` already lists `finance`. This `su - alice` was a new login, so it read `/etc/group` after Task 2. A shell she had opened before Task 2 would still lack it.

The second `id` comes from the `newgrp` shell. It asked for no password, because alice is a member. Its primary group is now `gid=1007(finance)`.

The two files differ only in their group. `try.txt` got `alice` and `q1-report.txt` got `finance`: a new file's group is the creating process's primary group (open(2)).

`chgrp finance try.txt` would fix the first file afterwards, since alice owns it and is in `finance`. But remembering `newgrp` every time is error-prone. Lab `users-permissions-umask-special` makes the folder do it, with the setgid bit.

```quiz
question: "You add bob to finance while he is logged in. Why can't he open /srv/finance yet?"
choices:
  - text: "His shell got its group list when he logged in, before the change"
    correct: true
    why: "Groups are copied into a process at login and inherited; the file changed, his shell didn't."
  - text: "Group changes take an hour to spread"
    why: "There is no delay: a new login sees the change at once."
  - text: "He must also be given the group's password"
    why: "Members need no group password; a new login (or newgrp) is enough."
```

## Summary

- A group gives a team access to a file or folder without giving it to everyone.
- Every account has one primary group, which its new files get, and can have many supplementary groups, which count in permission checks.
- You made the finance group and gave it the team's folder. The folder's mode didn't change, only who its group letters apply to.
- The option -G sets the whole list of supplementary groups. You saw it take Alice out of her old group, and used -a to add without removing.
- You made Carol the group's administrator, and she added Dave herself without being root.
- Groups are copied into a process when it starts, so a new membership takes effect at the next login.
- A new file gets its creator's primary group. You used newgrp to make one that belongs to the team.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Group identifier (GID) | The number of a group | Primary and supplementary |
| Primary group | The one group new files get, set in the account file | Primary and supplementary |
| Supplementary group | An extra group that counts in permission checks | Primary and supplementary |
| User private group | A group that holds only one user, as their primary group | Why every user gets a private group |
| Append (-a) | The option that adds a group and keeps the others | Part 2 |
| Group administrator | A user who may add and remove a group's members without being root | Group administrators and /etc/gshadow |
| Setuid root | A program that runs with root's power, whoever starts it | Part 3 |
| newgrp | A command that starts a shell with another primary group | When a membership takes effect |

## Verify

```console
labctl check users-accounts-groups
```

## Security lens

- Some groups are as good as root: a member of `sudo` can run any command (lab `users-accounts-sudo`), `shadow` can read every hash, `disk` can read raw disks. Notice it: `getent group sudo shadow disk adm`.
- A forgotten `-a` silently removes groups; an extra member silently adds access. Review membership with `getent group` and compare with who should be there.
- A group password lets anyone who knows it `newgrp` into the group. Notice it: field 2 of `/etc/gshadow` should be `!` or `*`. Stop it: `gpasswd -r finance` removes one.
- A group administrator can add anyone to that group without asking root: choose administrators as carefully as members.

## Further consideration

1. Debian gives each user a private group as their primary group. How would files in `/srv/finance` behave if every user's primary group were one shared `users` group instead?
2. A user is in 70 groups. Some network file systems carry only 16 groups per request. What might break, and where would you look?

## Reference

- [credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html): the primary and supplementary group IDs of a process, inherited across fork and exec, and the limit of 65536 (32 before Linux 2.6.4) (Concepts, Going deeper: how many groups)
- [initgroups(3)](https://man7.org/linux/man-pages/man3/initgroups.3.html): how a login reads the group list (Concepts)
- D. M. Ritchie and K. Thompson, ["The UNIX Time-Sharing System"](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html), The Bell System Technical Journal, July-August 1978 (revised from Communications of the ACM, July 1974): the nine bits for owner, group and everyone else (section 3.5, Introduction)
- [Red Hat Linux 9 Reference Guide, 6.4 User Private Groups](https://mirror.apps.cam.ac.uk/pub/doc/redhat/redhat9/rhl-rg-en-9/s1-users-groups-private-groups.html) (a university mirror of Red Hat's manual; on Debian, [adduser.conf(5)](https://manpages.debian.org/trixie/adduser/adduser.conf.5.en.html) says USERGROUPS gives each created non-system user their own group, default yes): the scheme, why the 022 group protection isn't needed, umask 002 with setgid team folders (Concepts)
- [group(5)](https://man7.org/linux/man-pages/man5/group.5.html) and [gshadow(5)](https://man7.org/linux/man-pages/man5/gshadow.5.html): the member list, the group password and the administrators (Concepts, Part 3)
- [groupadd(8)](https://manpages.debian.org/trixie/passwd/groupadd.8.en.html), [usermod(8)](https://manpages.debian.org/trixie/passwd/usermod.8.en.html): how groupadd picks the next GID, `-G` replaces the list, `-a` appends (Parts 1 and 2)
- [gpasswd(1)](https://manpages.debian.org/trixie/passwd/gpasswd.1.en.html): administrators with `-A`, `-a` and `-d` by an administrator, `-r` (Part 3)
- [newgrp(1)](https://man7.org/linux/man-pages/man1/newgrp.1.html) and [sg(1)](https://man7.org/linux/man-pages/man1/sg.1.html): a shell or command with another primary group (Part 4)
- [open(2)](https://man7.org/linux/man-pages/man2/open.2.html): a new file's group is the process's effective GID, or the directory's when it is setgid (Part 4)
- [id(1)](https://man7.org/linux/man-pages/man1/id.1.html): the current process's IDs against an account's (Concepts)
- [pam_unix(8)](https://man7.org/linux/man-pages/man8/pam_unix.8.html): the account check that forces an expired password to be changed (Part 3)
- [RFC 5531, Appendix A](https://www.rfc-editor.org/rfc/rfc5531.html#appendix-A): the AUTH_SYS credential, which carries at most 16 groups (Further consideration)
