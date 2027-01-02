# Users and permissions troubleshooting

## Introduction

**What it is, and the problem it solves.** On a shared Linux server, a ticket often reads "I can't": log in, save a file, run a command through sudo. Such a refusal comes from one of the layers this module taught: the account files, the login checks of Pluggable Authentication Modules (PAM), the permissions on files and folders, and the sudo policy. This lab is about the method of finding which one: reproduce the problem as the user, walk the layers in order, change one thing, and test again.

**Where it came from.** Each of those layers has its own story, told where the module teaches it: user numbers and permission bits in the primer `users-primer`, sudo in `users-accounts-sudo`, and PAM in `users-reading-pam`.

**Where this lab fits.** This is the module's last lesson. It uses what the series `users-accounts` and `users-permissions` and the readings `users-reading-directory` and `users-reading-pam` taught, and adds no new mechanism.

## Before you start

- `users-accounts-passwords`: the password field and the aging fields of `/etc/shadow`.
- `users-permissions-acls`: access control lists on files and folders, and reading `getfacl`.
- `users-accounts-sudo`: how sudo matches a rule.
- `users-reading-directory`: the stacks of Pluggable Authentication Modules (PAM).

## Scenario

Monday morning on `srv1`, the office server, three tickets are waiting:

1. **Ticket 1, Dave Lin:** "I can't log in. My password is `Dave-2026`, I'm sure of it, and I haven't changed it."
2. **Ticket 2, the web team (Alice and Carol):** "Nobody on the team can save anything in `/srv/web` any more. We can open the files, we just can't write."
3. **Ticket 3, Dave again:** "I'm supposed to run the log rotation with `sudo rotate-logs`. It asks for a password, though IT said it wouldn't, and then says I'm not allowed."

Each ticket has one cause on `srv1`. For each one: find the cause, fix it, and open nothing wider than the ticket needs. The web folder stays the web team's, and Dave gets no more from sudo than his rotation.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server, with the tickets | management only |

The people:

| User | Groups that matter here | Lab password |
|---|---|---|
| `alice` | `webteam` | `Alice-2026` |
| `bob` | neither | `Bob-2026` |
| `carol` | `webteam`, `sudo` | `Carol-2026` |
| `dave` | neither | `Dave-2026` |

**What's real here.** `srv1` is a container on the lab's virtual machine, not a whole server, but everything these tickets touch is real: the account files, PAM, the file permissions and sudo all work as on any Debian 13 server. Two things stand in for the real world:

- **Nobody sits at a login prompt.** You can't type a password at a console as Dave would. The lab's helper `try-login` does it for you: it starts a real `su` login from the unprivileged account `nobody`, gives it a terminal with `script`, and types the password after a second. So every PAM check runs exactly as for a person, and you see what that person would see.
- **Your terminal is root.** That is convenient for fixing, and misleading for testing, as the next section explains.

## Concepts for this lab

This lab teaches no new mechanism. It uses what the module's labs taught, and adds a way to work: reproduce, walk the layers, change one thing, test again.

### Reproduce it as the user, not as root

Root skips the very checks that refuse ordinary users. It reads any file, `su` asks it for no password, and the kernel's permission check never runs for it (lab `users-permissions-modes`). So a test run as root proves nothing about the user's problem. It is like testing a locked door with the master key.

This goes back to how Unix sorts processes: for permission checks there are privileged ones, whose effective user identifier (UID), the one the kernel checks, is 0, and which "bypass all kernel permission checks", and everyone else ([capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html)). A root test only ever exercises the first kind.

Reproduce each ticket *as the user* instead:

| To test | Do it as the user with |
|---|---|
| a password login | `try-login NAME PASSWORD` (this lab's helper: a real `su` login, started from the unprivileged account `nobody`, so every PAM check runs) |
| a file or folder | `runuser -u NAME -- COMMAND`, or `su - NAME` for a whole login with its groups |
| a sudo command | `runuser -u NAME -- sudo -n COMMAND` (`-n`: fail at once instead of asking for a password) |

In the table, `runuser -u NAME --` runs the rest of the line as `NAME` without asking for a password (only root may do that), and `--` marks where the command starts.

Then read the message word for word. "Permission denied", "Operation not permitted", "Authentication failure" and "not allowed to execute" come from different places, so the message itself tells you which layer to look at first. The first two are the kernel's own: each is the standard text of a separate error number that a system call sets when it refuses ([errno(3)](https://man7.org/linux/man-pages/man3/errno.3.html)). The other two are written by PAM and by sudo, programs that decide for themselves and then print their own words.

### Walk the layers in order

A login, a file access and a sudo command each pass through layers, like a visitor passing a front desk, then a badge reader, then a room key. The first layer that says no is the cause. Check them in order. At each one, compare what the system holds with what it should hold, and compare with a user for whom it works:

```mermaid
flowchart TD
  T[A ticket] --> K{Which kind?}
  K -- login --> L1[Does the system know the account?<br/>getent passwd]
  L1 --> L2[What does the password layer hold?<br/>getent shadow, passwd -S]
  L2 --> L3[What do the account checks say?<br/>chage -l, the shell field]
  L3 --> L4[What did the login log?<br/>journalctl]
  K -- file --> F1[Walk the path: every folder<br/>namei -l]
  F1 --> F2[At each step: which class<br/>does the user fall in?]
  F2 --> F3[Read every entry that decides it<br/>ls -l, getfacl, id in a new login]
  K -- sudo --> S1[What does the policy name?<br/>sudo -l -U]
  S1 --> S2[What does sudo compare with the rule?<br/>the command line as sudo sees it]
  S2 --> S3[What did sudo log?<br/>journalctl _COMM=sudo]
```

### One change at a time, then test again as the user

Make the smallest change that explains the symptom. Run the user's own test again, and only then move on. A fix that also opens something else (a mode of `777`, a user added to `sudo`) closes this ticket and opens the next one. That is why this lab's **Checks** include two baselines that must keep passing.

## Part 1 — Ticket 1: Dave can't log in

### Where a password login can stop

A login by password passes three questions in order (the reading `users-reading-directory`):

1. Is there such an account? The Name Service Switch (NSS) looks the name up.
2. Does the password match what is stored? PAM's `auth` stack checks.
3. May this account log in now? PAM's `account` stack checks.

Each answer lives in a different place. And two different causes can print the same "Authentication failure", so the message alone doesn't tell you which.

```show
title: "Where a password login can stop"
text: "Step through a password login on srv1 and the evidence each layer leaves."
simplifies: "The session step, which runs only after a success, is left out."
stage:
  nodes:
    user: {at: [40, 130], icon: "🧑", label: "the user"}
    nss: {at: [220, 40], kind: server, label: "1. account known?"}
    auth: {at: [400, 130], kind: server, label: "2. password matches?"}
    acct: {at: [220, 220], kind: server, label: "3. may log in now?"}
    shell: {at: [600, 130], icon: "💻", label: "shell"}
  links:
    - user-nss
    - nss-auth
    - auth-acct
    - acct-shell
tables:
  "where to look":
    columns: [layer, evidence]
    rows: []
simulate:
  - caption: "NSS looks the name up. An unknown name never gets further."
    send: [{from: user, to: nss, label: "name", color: "#1c7ed6"}]
    tables: {"where to look": {set: [["account", "getent passwd NAME"]]}}
  - caption: "PAM's auth stack compares the typed password with field 2 of /etc/shadow. The user sees only that it failed, not why."
    send: [{from: nss, to: auth, label: "password", color: "#1c7ed6"}]
    tables: {"where to look": {set: [["password", "getent shadow NAME, passwd -S NAME"]]}}
  - caption: "PAM's account stack reads the aging and expiry fields. It prints its own message when it refuses."
    send: [{from: auth, to: acct, label: "ok so far", color: "#1c7ed6"}]
    tables: {"where to look": {set: [["account checks", "chage -l NAME"]]}}
  - caption: "Last, the login runs the program in field 7 of /etc/passwd. A shell that refuses logins ends it here, with a message of its own."
    send: [{from: acct, to: shell, label: "start field 7", color: "#2b8a3e"}]
    tables: {"where to look": {set: [["shell", "getent passwd NAME, field 7"]]}}
```

### Work it

Reproduce it, first with Dave's password and then with one you know is wrong. Then try a working account, so you have something to compare with:

```bash on:srv1
try-login dave Dave-2026
try-login dave not-his-password
try-login alice Alice-2026
journalctl -q --no-pager _COMM=su | tail -n 6
```

| Part of the command | What it does |
|---|---|
| `try-login NAME PASSWORD` | a real `su` login as `NAME`, from the account `nobody`; prints what the login printed, then `result: login ok` or `result: login failed` |
| `journalctl -q --no-pager` | print the system journal, without the informational header (`-q`) and without paging |
| `_COMM=su` | only messages from programs named `su` |
| `\| tail -n 6` | only the last 6 lines |

From a run of this lab, before any fix (the journal shortened to the lines of one attempt):

```text
su: Authentication failure
result: login failed
su: Authentication failure
result: login failed
LOGGED-IN-AS alice
result: login ok
srv1 su[222]: pam_unix(su-l:auth): authentication failure; logname= uid=65534 euid=0 tty=/dev/pts/1 ruser=nobody rhost=  user=dave
srv1 su[222]: FAILED SU (to dave) nobody on pts/1
```

Read it in two blocks.

- **The three logins.** The right password and a wrong one end identically for Dave, while Alice's login works. So `try-login` itself works, and the problem is Dave's.
- **The journal.** Each line starts with the host, the program and its process number (`srv1 su[222]`). `pam_unix(su-l:auth)` names the PAM module (`pam_unix`), the PAM service (`su-l`, the file `/etc/pam.d/su-l`) and the stack (`auth`). `uid=65534` and `ruser=nobody` are the account `try-login` starts from, and `user=dave` is the account asked for. The second line is `su`'s own summary.

So the journal names the layer: the auth stack. The account is known, and the account checks were never reached. Now walk the layers yourself, and compare Dave's lines with Alice's, field by field:

```bash on:srv1
getent passwd dave alice
getent shadow dave alice
passwd -S dave
passwd -S alice
chage -l dave
```

| Command | Shows |
|---|---|
| `getent passwd dave alice` | both accounts as the system finds them through NSS: the seven fields of `/etc/passwd` (lab `users-accounts-passwd-shadow`) |
| `getent shadow dave alice` | both accounts' lines of `/etc/shadow`: field 2 holds what the password is checked against, the later fields the aging dates (lab `users-accounts-passwords`) |
| `passwd -S NAME` | one status line per account; passwd(1) lists what its fields mean |
| `chage -l dave` | Dave's aging and expiry dates, in words |

**Predict.** The journal names the auth stack, not the account stack. Which layers of the card above does that rule out, and which file does it leave you to read?

**Task 1.** Let Dave log in again with his own password, `Dave-2026`, without setting a new one, then test as he would:

```bash on:srv1
try-login dave Dave-2026
```

### What happened

When `try-login dave Dave-2026` prints `result: login ok`, the ticket is closed. Before moving on, explain to yourself two things. Why did the journal say `auth` and not `account`? And why did a wrong password and the right one give the same message? The auth stack only knows "no match", whatever the reason.

Setting a *new* password would also have closed the ticket, and hidden the cause. That is why the task asked you not to.

## Part 2 — Ticket 2: the web team can't write

### Walk the path

To create a file, the user needs `x` on every folder of the path, and `w` and `x` on the last one (lab `users-permissions-modes`). Think of it as walking through a building: you need to pass every door on the way, and the last room must let you put something in.

At each folder the kernel picks one class for the user: owner, group or others. On a folder with an access control list (ACL), more entries take part (lab `users-permissions-acls`). `namei -l PATH` prints the owner, group and mode of every component of a path, so you can follow the kernel's walk.

```show
title: "Walking /srv/web as alice"
text: "Step through the kernel's walk to create /srv/web/new.html, and what to read at each step."
simplifies: "The folders / and /srv are drawn as one step; both must give alice x."
stage:
  nodes:
    alice: {at: [40, 130], icon: "🧑", label: "alice (webteam)"}
    top: {at: [220, 130], icon: "📁", label: "/ and /srv"}
    web: {at: [420, 130], icon: "📁", label: "/srv/web"}
    file: {at: [600, 130], icon: "📄", label: "new.html"}
  links:
    - alice-top
    - top-web
    - web-file
tables:
  "the walk":
    columns: [component, needs, read it with]
    rows: []
simulate:
  - caption: "Each folder on the way must give alice x, in whichever class she falls."
    send: [{from: alice, to: top, label: "search", color: "#1c7ed6"}]
    tables: {"the walk": {set: [["/ and /srv", "x", "namei -l"]]}}
  - caption: "The last folder must give w and x: creating a file adds a name to it."
    send: [{from: top, to: web, label: "add a name", color: "#1c7ed6"}]
    tables: {"the walk": {set: [["/srv/web", "w and x", "ls -ld, getfacl"]]}}
  - caption: "Which class? alice is not the owner. Is a group of hers the folder's group, or named in an entry? Her groups come from a new login, not from an old shell."
    tables: {"the walk": {set: [["alice's groups", "membership in the group that decides", "id alice, su - alice -c id"]]}}
  - caption: "Only when the folder allows it is the new file made, with a mode from the umask or the folder's defaults."
    send: [{from: web, to: file, label: "create", color: "#2b8a3e"}]
```

### Work it

Reproduce it as Alice. Then walk the path, and read the last folder completely:

```bash on:srv1
runuser -u alice -- touch /srv/web/new.html
namei -l /srv/web/index.html
ls -ld /srv/web
getfacl -p /srv/web
id alice
```

| Command | Shows |
|---|---|
| `runuser -u alice -- touch /srv/web/new.html` | Alice's attempt to create an empty file there |
| `namei -l PATH` | one line per component of the path, from `/` down: mode, owner, group, name |
| `ls -ld /srv/web` | the folder itself (`-d`), not its contents, in long form (`-l`) |
| `getfacl -p /srv/web` | every ACL entry of the folder; `-p` keeps the leading `/` in the name |
| `id alice` | Alice's user number and every group she is in, as a new login would get them |

From a run of this lab, before any fix (the output of `ls -ld` and `getfacl` left for you to read):

```text
touch: cannot touch '/srv/web/new.html': Permission denied
f: /srv/web/index.html
drwxr-xr-x root root    /
drwxr-xr-x root root    srv
drwxr-sr-x root webteam web
-rw-rw-r-- root webteam index.html
uid=1000(alice) gid=1000(alice) groups=1000(alice),1004(webteam)
```

Read it top down:

- **The error**: the kernel refused Alice, with "Permission denied".
- **`namei`**: `/` and `srv` give others `r-x`, so Alice can pass them. `web` is owned by `root`, its group is `webteam`, and the `s` in the group's place is the setgid bit (lab `users-permissions-umask-special`).
- **`id alice`**: Alice is in `webteam` (group 1004), the folder's group.

`ls -ld` shows a `+` after the folder's mode: the folder has an ACL. Read `getfacl`'s output, and work out which entry decides for a member of `webteam`.

**Predict.** Before you change anything: which part of the output gives a member of `webteam` the `w` it needs?

**Task 2.** Let the members of `webteam` create and remove files in `/srv/web` again, keeping it closed to everyone else, then test as Alice and as Bob:

```bash on:srv1
runuser -u alice -- sh -c 'touch /srv/web/new.html && rm /srv/web/new.html && echo alice ok'
runuser -u bob -- touch /srv/web/bob.html
```

### What happened

When it works, the first command prints `alice ok` and Bob's `touch` is still refused.

Notice what you did *not* change: the folder's owner, its group, and the others class, which still give Bob only `r-x`. A fix of `chmod 777` or `chmod o+w` would also have let Alice write, but along with everyone else on the server. The baseline check would have caught it.

Before closing the ticket, write down in one sentence which entry decided and why, so that the next person can find it faster.

## Part 3 — Ticket 3: sudo refuses the rotation

### What sudo compares

sudo doesn't compare what you *typed* with the rule. It works in two steps (sudoers(5), lab `users-accounts-sudo`):

1. **Find the program.** A name without a slash is looked up in sudo's own list of folders, `secure_path`, not in your `PATH`.
2. **Compare.** sudo compares that full path, and the arguments, with each rule.

If no rule matches, there is no `NOPASSWD` to apply. So sudo asks for the password first and refuses afterwards, which is the order Dave describes.

```show
title: "From what dave types to what sudo compares"
text: "Step through sudo handling dave's sudo rotate-logs."
simplifies: "The host and run-as parts of the rule match here and aren't drawn."
stage:
  nodes:
    dave: {at: [40, 130], icon: "🧑", label: "dave"}
    sudo: {at: [240, 130], kind: server, label: "sudo"}
    path: {at: [440, 40], icon: "🔎", label: "secure_path"}
    policy: {at: [440, 220], icon: "📄", label: "/etc/sudoers.d"}
  links:
    - dave-sudo
    - sudo-path
    - sudo-policy
tables:
  "sudo's view":
    columns: [step, value, read it with]
    rows: []
simulate:
  - caption: "dave types a name without a slash."
    send: [{from: dave, to: sudo, label: "rotate-logs", color: "#1c7ed6"}]
    tables: {"sudo's view": {set: [["typed", "rotate-logs", ""]]}}
  - caption: "sudo searches its secure_path, folder by folder, and takes the first file of that name it finds."
    send: [{from: sudo, to: path, label: "find rotate-logs", color: "#1c7ed6"}]
    tables: {"sudo's view": {set: [["runs", "the first match in secure_path", "grep secure_path /etc/sudoers"]]}}
  - caption: "It compares that full path, and the arguments, with every rule for dave."
    send: [{from: sudo, to: policy, label: "full path + arguments", color: "#1c7ed6"}]
    tables: {"sudo's view": {set: [["rule names", "what sudo -l -U dave prints", "sudo -l -U dave"]]}}
  - caption: "No match: no NOPASSWD applies, so sudo asks for dave's password, then refuses and logs 'command not allowed'."
    ports: {sudo:dave: {text: "not allowed", tone: bad}}
```

### Work it

Reproduce it as Dave. Then put what the rule names next to what sudo would run:

```bash on:srv1
runuser -u dave -- sudo -n rotate-logs
sudo -l -U dave
grep secure_path /etc/sudoers
ls -l /usr/local/sbin /usr/local/bin
journalctl -q --no-pager _COMM=sudo | tail -n 3
```

| Command | Shows |
|---|---|
| `runuser -u dave -- sudo -n rotate-logs` | Dave's command, as Dave; `-n` fails at once instead of waiting for a password |
| `sudo -l -U dave` | the rules sudo finds for Dave (`-l` list, `-U` for another user; root may ask) |
| `grep secure_path /etc/sudoers` | the line that sets sudo's search folders |
| `ls -l /usr/local/sbin /usr/local/bin` | the files in two of the folders sudo searches |
| `journalctl … _COMM=sudo \| tail -n 3` | the last 3 lines sudo logged |

From a run of this lab, before any fix (`sudo -l` shortened to the rule, and the last two commands left for you to read):

```text
sudo: a password is required
User dave may run the following commands on srv1:
    (root) NOPASSWD: /usr/local/bin/rotate-logs
Defaults	secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
```

Read it line by line:

- **"a password is required"**: `-n` made sudo fail instead of asking. It means no rule with `NOPASSWD` matched what sudo was about to run.
- **The rule**: `(root)` is the user Dave may run as, `NOPASSWD:` means no password is asked, and the rest is the one program the rule allows, by full path.
- **`secure_path`**: the folders sudo searches, in order, separated by `:`.

Put what the rule names beside what sudo runs for `rotate-logs` from its `secure_path`, and compare them.

**Predict.** sudo said "a password is required". Which of the two steps in "What sudo compares" can leave no NOPASSWD rule matching?

**Task 3.** Make `sudo rotate-logs` work for Dave without a password, and allow him nothing else. Edit with `visudo -f` so a typo can't break sudo, then test as Dave:

```bash on:srv1
runuser -u dave -- sudo -n rotate-logs
runuser -u dave -- sudo -n id
```

### What happened

When it works, the first command prints a line starting `rotated:`, and `sudo -n id` is still refused. The second baseline check confirms the refusal. Now `sudo -l -U dave` and the program sudo runs agree exactly.

Think about which of the possible fixes is safest: changing the rule, or moving the program. A `NOPASSWD` rule trusts the file it names, so that file and its folder must be writable by root only. Check that with `ls -l` on both.

## Summary

- Reproduce a problem as the user who has it. Root skips the checks that refuse ordinary users, so a test as root proves nothing.
- Read the message word for word. The kernel, PAM and sudo each use their own words, so the message points to a layer.
- A login, a file access and a sudo command each pass through layers. Check them in order; the first one that says no is the cause.
- Compare what the system holds with what it should hold, and with a user for whom it works.
- Make the smallest change that explains the symptom, then run the user's own test again.
- A good fix opens nothing wider than the ticket needs, and the two baseline checks prove that yours didn't.
- You worked three tickets with this one method: a login, a shared folder and a sudo command.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Reproduce | Make the problem happen again, as the user who reported it | Reproduce it as the user, not as root |
| Layer | One of the checks a request passes, each able to say no | Walk the layers in order |
| Baseline check | A check that must stay green, so a fix can't open too much | One change at a time, then test again as the user |
| Name Service Switch (NSS) | What looks a user's name up | Part 1 |
| auth stack | The PAM checks that ask whether the user is who they claim to be | Part 1 |
| account stack | The PAM checks that ask whether the account may log in now | Part 1 |

## Verify

```console
labctl check users-troubleshooting
```

The **Checks** panel runs the same checks: one per ticket, plus two baselines that must stay green, so a fix that opens too much fails.

## Further consideration

1. Ticket 1 would have been "fixed" by giving Dave a new password. What would that have hidden, and why might it matter if the same thing happened to ten accounts overnight?
2. Several commands show a folder's permissions, each in its own way. What would you put on a team's checklist so that the next person knows which one to read first?
3. How would you write sudo rules so that a program moved by a package update doesn't silently break them, or silently allow a different program?

## Reference

- [pam.d(5)](https://man7.org/linux/man-pages/man5/pam.d.5.html) and [pam_unix(8)](https://man7.org/linux/man-pages/man8/pam_unix.8.html): the auth and account stacks, and what pam_unix logs (Part 1)
- [shadow(5)](https://man7.org/linux/man-pages/man5/shadow.5.html), [passwd(1)](https://man7.org/linux/man-pages/man1/passwd.1.html) and [chage(1)](https://man7.org/linux/man-pages/man1/chage.1.html): the password and aging fields and `passwd -S` (Part 1)
- [su(1)](https://man7.org/linux/man-pages/man1/su.1.html), [runuser(1)](https://man7.org/linux/man-pages/man1/runuser.1.html) and [script(1)](https://man7.org/linux/man-pages/man1/script.1.html): how `try-login` runs a real login from an ordinary account (Concepts)
- [namei(1)](https://man7.org/linux/man-pages/man1/namei.1.html): every component of a path with its owner and mode (Part 2)
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html) and [acl(5)](https://man7.org/linux/man-pages/man5/acl.5.html): the permission check on each component, with access control lists (Part 2)
- [getfacl(1)](https://man7.org/linux/man-pages/man1/getfacl.1.html): how to read a file's or folder's ACL (Part 2)
- [sudoers(5)](https://man7.org/linux/man-pages/man5/sudoers.5.html) and [sudo(8)](https://man7.org/linux/man-pages/man8/sudo.8.html): `secure_path`, full-path matching, `NOPASSWD`, `-n` and `-l -U` (Part 3)
- [visudo(8)](https://man7.org/linux/man-pages/man8/visudo.8.html): editing a drop-in with a syntax check (Part 3)
- [journalctl(1)](https://man7.org/linux/man-pages/man1/journalctl.1.html): reading su's and sudo's messages (Parts 1 and 3)
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): privileged processes, effective UID 0, bypass all kernel permission checks (Concepts)
- [errno(3)](https://man7.org/linux/man-pages/man3/errno.3.html): "Permission denied" and "Operation not permitted" as two separate error numbers set by system calls (Concepts)
