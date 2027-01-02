# su, sudo and the sudoers policy

## Introduction

**What it is, and the problem it solves.** Some people need some of root's power: an administrator needs all of it, a helpdesk needs to reset passwords and nothing more. Handing out root's password gives everyone all of it, and the log can't tell them apart. `sudo` solves that: it runs one command as root after you type *your own* password, only if a policy file allows you that command, and it logs who ran what.

**Where it came from.** The sudo program is older than Linux. Bob Coggeshall and Cliff Spencer wrote the first sudo around 1980, at the Department of Computer Science of the State University of New York at Buffalo, on a VAX-11/750 running 4.1BSD. In 1991 Dave Hieb and Jeff Nieusma wrote a new version with an enhanced policy format, under contract to The Root Group. In 1994 Todd C. Miller, who had maintained it informally at the University of Colorado Boulder, made a public release of "CU sudo" (version 1.3), and he still maintains sudo today ([sudo.ws, A Brief History of Sudo](https://www.sudo.ws/about/history/)).

**Where this lab fits.** This is the last lab of the series `users-accounts`. It works on the accounts and groups of `users-accounts-groups`, and the primer `users-primer` explains why root's power is split up at all. The series `users-permissions` comes next.

## Before you start

- `users-accounts-groups`: groups, when a new membership takes effect, and Carol's first login. This lab works on the same accounts, so do it first.

## Scenario

Three people need some of root's power on `srv1`, and nobody may know a root password, because `srv1` has none:

- **Carol**, the new IT administrator, needs all of it.
- **Dave**, on the helpdesk, needs to reset forgotten passwords and nothing more.
- **Alice** runs the nightly backup. A colleague wrote a rule for her last month, and it has never worked.

In this lab you compare `su` with `sudo`, write the rules that hand out root's power piece by piece, and find out why a rule sudo should obey is ignored.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

> **What's real here.** The sudo, the policy files, the password checks and the log are Debian's own, and they behave as on any Debian server. Two things differ from a real one. First, `srv1` is a container that shares the kernel of the lab's virtual machine (VM); that changes nothing sudo does. Second, the terminal you open on `srv1` is already a root shell, so you type `usermod` or `visudo` without `sudo` in front. On a real server you would log in as yourself and put `sudo` before each of those commands. There is also only one server, so the "which host" part of every rule below always means `srv1`.

## Concepts for this lab

The primer explains why root's power is split up and handed out (`users-primer`). This lab uses three ideas.

### Two ways to become someone else

`su` ("substitute user") starts a whole shell as another user, root by default. You must give *that user's* password. So everyone who uses it must know root's password, the shell can do anything, and the log only says that someone became root.

`sudo` runs *one command* as another user. You give *your own* password, and a policy file must say you may run that command (sudo(8)). The policy can allow everything, one command, or one command with only some arguments, per user or per group. Every use is logged with who ran what. Nobody needs root's password at all. That is why Debian's installer can leave root without one, as on `srv1` (lab `users-accounts-passwords` showed the `*` in root's password field).

| | `su` | `sudo` |
|---|---|---|
| password asked | the target's (root's) | your own |
| what you get | a whole shell | one command (or a shell, if allowed) |
| who may | anyone who knows the password | whoever the policy names |
| what is logged | that a user became root | each command, with user, directory and arguments |

One exception: when root itself runs `su`, it asks for nothing. Logins and password checks on Linux go through **Pluggable Authentication Modules (PAM)**, a library of small checks that each program lists in a file under `/etc/pam.d`. `/etc/pam.d/su` lists `pam_rootok`, a module that lets root through without a password. That is how you used `su - alice` without a password in lab `users-accounts-groups`, and how this lab's commands become another user.

### The policy: /etc/sudoers

sudo reads its rules from `/etc/sudoers` and the files that file includes (sudoers(5)). A rule says **who** may run **what**, **as whom**, and **where**. Here is Debian's rule for administrators, with the parts named underneath:

```text
%sudo   ALL=(ALL:ALL) ALL
who     where=(as user:as group) commands
```

Read it left to right:

| Part | In this rule | Means |
|---|---|---|
| who | `%sudo` | the group `sudo`; the `%` marks a group, a plain name is one user |
| where | `ALL` | on any host; this matters only when one file is shared by many servers |
| as whom | `(ALL:ALL)` | as any target user and any target group |
| commands | `ALL` | any command |

A command in a rule is a full path, such as `/usr/bin/passwd`. It may be followed by the arguments allowed, and those may use shell-style wildcards (Part 2).

Debian's `/etc/sudoers` ends with `@includedir /etc/sudoers.d`. That line pulls in the files of the folder `/etc/sudoers.d`, so packages and administrators add rules as separate files there instead of editing the main one.

### visudo: never break sudo

A typo in the policy can leave nobody able to use sudo. On a server without a root password, that locks everyone out of root. `visudo` protects you: it lets you edit a copy, checks the copy's syntax, and only then puts it in place (visudo(8)). Two options matter here:

- `visudo -f FILE` edits another policy file, such as one in `/etc/sudoers.d`, with the same check;
- `visudo -c` checks the whole policy without changing anything.

## Part 1 — A full administrator

### The idea

Carol needs everything root can do. Debian's policy already gives that to the group `sudo`. So making Carol an administrator is just a group membership, and removing her later is one too. Nobody has to edit the policy.

### See it

First read the policy as it is, without its comments and blank lines, and ask sudo what Carol may run today:

```bash on:srv1
grep -vE '^#|^$' /etc/sudoers
sudo -l -U carol
```

- `grep -v` prints the lines that do *not* match; `-E` lets the pattern use `|` for "or". The pattern `^#|^$` matches lines that start with `#` (comments) or are empty.
- `sudo -l` lists what a user may run; `-U carol` names the user to ask about. Only root, or someone sudo lets run anything, may ask about others (sudo(8)).

```text
Defaults	env_reset
Defaults	mail_badpass
Defaults	secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
Defaults	use_pty
root	ALL=(ALL:ALL) ALL
%sudo	ALL=(ALL:ALL) ALL
@includedir /etc/sudoers.d
User carol is not allowed to run sudo on srv1.
```

The last line is sudo's answer about Carol: she isn't `root` and she isn't in `sudo`, so no rule names her. Above it is the policy itself. The `Defaults` lines set how sudo runs every command (sudoers(5)):

| Line | What it does |
|---|---|
| `env_reset` | starts the command with a small, clean set of environment variables instead of yours |
| `mail_badpass` | sends mail to the administrator when someone gives a wrong password |
| `secure_path` | the only `PATH`, the list of folders searched for commands, that sudo uses |
| `use_pty` | runs the command in a terminal of its own, so a program left running after sudo ends can't reach yours |

Then come two rules: `root` and the group `sudo` may run anything as anyone. The `@includedir` line reads the files in `/etc/sudoers.d`.

**Why those defaults.** The sudoers(5) manual gives security reasons for three of them ([sudoers(5)](https://man7.org/linux/man-pages/man5/sudoers.5.html)):

- **A clean environment.** Environment variables change how programs behave, and the manual says it is not possible to block every dangerous one, so it encourages starting each command with a minimal set.
- **A fixed search path.** secure_path helps protect programs that run other commands without setting `PATH` to a safe value, since otherwise a user with limited privileges may be able to run arbitrary commands by manipulating `PATH`.
- **A terminal of its own.** A malicious program run under sudo may be able to inject commands into the user's terminal, or leave a background process holding on to it. Running the command in a separate pseudo-terminal (a terminal made in software) stops that, and sudo 1.9.14 and later turn the option on by default.

The card follows one command through sudo once Carol is in the group. sudo's program file carries the **setuid** bit, which makes it start as root whoever runs it; lab `users-permissions-umask-special` shows how that bit works.

```show
title: "What sudo checks before it runs a command"
text: "Step through carol running sudo cat /etc/shadow after she joins the sudo group."
simplifies: "sudo's ticket timer, which skips the password for a few minutes after a success, is folded into the password step."
stage:
  nodes:
    carol: {at: [60, 130], icon: "🧑", label: "carol"}
    sudo: {at: [260, 130], kind: server, label: "sudo (setuid root)"}
    policy: {at: [460, 40], icon: "📄", label: "/etc/sudoers"}
    pam: {at: [460, 220], icon: "🔑", label: "PAM"}
    cmd: {at: [660, 130], icon: "⚙", label: "cat, as root"}
  links:
    - carol-sudo
    - sudo-policy
    - sudo-pam
    - sudo-cmd
tables:
  "sudo's answer":
    columns: [question, answer]
    rows: []
simulate:
  - caption: "carol types sudo cat /etc/shadow. Because sudo's file has the setuid bit, sudo starts as root, but it knows carol started it."
    send: [{from: carol, to: sudo, label: "cat /etc/shadow", color: "#1c7ed6"}]
  - caption: "sudo looks for a rule that matches carol, this host, the target user root and the full path /usr/bin/cat. %sudo ALL=(ALL:ALL) ALL matches, because carol is in sudo."
    send: [{from: policy, to: sudo, label: "%sudo ALL=(ALL:ALL) ALL", color: "#1c7ed6"}]
    tables: {"sudo's answer": {set: [["a rule matches?", "yes: %sudo"]]}}
  - caption: "It asks PAM to check carol's own password, not root's. Nobody had to tell carol root's password."
    send: [{from: sudo, to: pam, label: "carol's password", color: "#1c7ed6"}]
    tables: {"sudo's answer": {set: [["a rule matches?", "yes: %sudo"], ["password", "carol's: ok"]]}}
  - caption: "It logs the command under carol's name, then runs it as root in a clean environment."
    send: [{from: sudo, to: cmd, label: "run as uid 0", color: "#2b8a3e"}]
    tables: {"sudo's answer": {set: [["logged", "carol : USER=root ; COMMAND=/usr/bin/cat /etc/shadow"]]}}
  - caption: "Outcome: one command ran as root, allowed by a group rule, checked with carol's own password, and recorded with her name. Part 3 finds such a record in the journal."
```

**Predict.** After the next command, Carol is in `sudo`. Her shells that were already open don't have the new group yet (lab `users-accounts-groups`). Will `sudo -l -U carol` already show her rule?

**Task 1.** Make Carol a full administrator through the `sudo` group, and list what she may run. `usermod -aG sudo carol` **a**dds (`-a`) the group `sudo` to her supplementary **G**roups (`-G`) and keeps the ones she has:

```bash on:srv1
usermod -aG sudo carol
sudo -l -U carol
```

### What happened

```text
User carol may run the following commands on srv1:
    (ALL : ALL) ALL
```

The line `(ALL : ALL) ALL` is the `%sudo` rule as it applies to her: as any user and group, any command.

`sudo -l -U` read the account database as it is now, so it showed the rule at once. Carol's own shells get the group at her next login.

Her power now comes from one line of `/etc/group`. Removing her from `sudo` (`gpasswd -d carol sudo`) takes it away without touching the policy. Because sudo asks for *her* password, nobody had to share root's, and each command she runs is logged under her name (Part 3).

```quiz
question: "A server's root account has * in /etc/shadow, and its sudo policy names some users. Who can become root?"
choices:
  - text: "Root itself, and anyone the sudo policy allows, with their own password"
    correct: true
    why: "* blocks password logins as root; sudo checks the caller's password instead."
  - text: "Nobody, ever"
    why: "sudo doesn't need root's password; the policy decides."
  - text: "Anyone who runs su with an empty password"
    why: "su asks for root's password, and * matches no password at all."
```

## Part 2 — A narrow rule with visudo

### The idea

The helpdesk resets passwords for people who forgot theirs. Full sudo would also give it every file, every account and root's own password. A good rule allows exactly the task: `passwd` followed by a user's name, and never root's.

### How sudo matches a command line

sudo compares the full path of the command and its arguments with the rule. Two tools let a rule allow some argument lines and not others (sudoers(5), "Wildcards"):

- **Wildcards**, as in the shell: `*` matches any text, and `[A-Za-z]` matches one letter, upper or lower case.
- **`!`** in front of a command refuses it, even if another part of the rule allows it.

sudoers(5) gives this very example, which you will use:

```text
%helpdesk ALL=(root) /usr/bin/passwd [A-Za-z]*, !/usr/bin/passwd *root*
```

It has two parts, separated by a comma:

| Part | Matches | Effect |
|---|---|---|
| `/usr/bin/passwd [A-Za-z]*` | `passwd` with an argument that starts with a letter | allowed |
| `!/usr/bin/passwd *root*` | `passwd` with `root` anywhere in its arguments | refused |

The letter at the start rules out two dangerous lines. Plain `passwd`, with no argument, would change the password of whoever runs it, and under sudo that is root. `passwd -d bob` starts with a dash, an option (`-d` deletes bob's password).

```show
title: "Matching dave's command lines against the helpdesk rule"
text: "Step through five command lines dave might try, against the rule's allow part and its deny part, the one marked with !. The result column is sudo's own answer."
simplifies: "sudo also matches the host and the target user; both are the same for all five here. The two middle columns explain the result; only the last one was printed."
scene: {type: table, from: "users-accounts-sudo Task 2, sudo -l -U dave COMMAND on srv1 (Debian 13), Dec 19 run"}
tables:
  "%helpdesk ALL=(root) …":
    columns: [command line, "allow part: passwd [A-Za-z]*", "deny part: !passwd *root*", "sudo's answer (-l -U dave)"]
    rows: []
simulate:
  - caption: "passwd carol: carol starts with a letter, so the allow part matches; it doesn't contain root, so the deny part doesn't."
    tables: {"%helpdesk ALL=(root) …": {set: [["/usr/bin/passwd carol", match, "no match", allowed]]}}
    mark: {"%helpdesk ALL=(root) …": {"/usr/bin/passwd carol": {"sudo's answer (-l -U dave)": ok}}}
  - caption: "passwd root matches the allow part too, but it also matches the deny part, and a deny match wins."
    tables: {"%helpdesk ALL=(root) …": {set: [["/usr/bin/passwd root", match, match, refused]]}}
    mark: {"%helpdesk ALL=(root) …": {"/usr/bin/passwd root": {"deny part: !passwd *root*": bad, "sudo's answer (-l -U dave)": bad}}}
  - caption: "passwd with no argument would change root's own password. The allow part needs an argument that starts with a letter, so nothing allows it."
    tables: {"%helpdesk ALL=(root) …": {set: [["/usr/bin/passwd", "no match", "-", refused]]}}
    mark: {"%helpdesk ALL=(root) …": {"/usr/bin/passwd": {"allow part: passwd [A-Za-z]*": bad, "sudo's answer (-l -U dave)": bad}}}
  - caption: "passwd -d bob would delete bob's password. -d starts with a dash, not a letter, so the allow part doesn't match."
    tables: {"%helpdesk ALL=(root) …": {set: [["/usr/bin/passwd -d bob", "no match", "-", refused]]}}
    mark: {"%helpdesk ALL=(root) …": {"/usr/bin/passwd -d bob": {"allow part: passwd [A-Za-z]*": bad, "sudo's answer (-l -U dave)": bad}}}
  - caption: "id is refused because no rule mentions it at all. Of the five, only a reset of a named user's password gets through."
    tables: {"%helpdesk ALL=(root) …": {set: [["/usr/bin/id", "-", "-", refused]]}}
    mark: {"%helpdesk ALL=(root) …": {"/usr/bin/id": {"sudo's answer (-l -U dave)": bad}}}
```

**Predict.** If you save a file with a missing comma or an extra one, what will `visudo` do?

**Task 2.** Write the helpdesk rule in a file of its own, `/etc/sudoers.d/helpdesk`. `visudo -f` opens it in the editor; type the rule, save and quit:

```bash on:srv1
visudo -f /etc/sudoers.d/helpdesk
```

```text
%helpdesk ALL=(root) /usr/bin/passwd [A-Za-z]*, !/usr/bin/passwd *root*
```

The `(root)` means the helpdesk may run these commands as root only, not as any user.

Then ask sudo what Dave, who is in `helpdesk`, may run. The second line is a loop that asks about four exact command lines, one at a time:

```bash on:srv1
sudo -l -U dave
for c in "/usr/bin/passwd carol" "/usr/bin/passwd root" "/usr/bin/passwd" "/usr/bin/id"; do sudo -l -U dave $c >/dev/null && echo "allowed: $c" || echo "refused: $c"; done
```

- `sudo -l -U dave COMMAND` answers "may dave run exactly this?" without running anything. Its exit code is the answer: success means allowed.
- `>/dev/null` throws away what it prints, so only the exit code is used.
- `&& echo "allowed: …" || echo "refused: …"` prints one word or the other, depending on that exit code.

### What happened

```text
User dave may run the following commands on srv1:
    (root) /usr/bin/passwd [A-Za-z]*, !/usr/bin/passwd *root*
allowed: /usr/bin/passwd carol
refused: /usr/bin/passwd root
refused: /usr/bin/passwd
refused: /usr/bin/id
```

The first two lines are Dave's rule, read from your new file. The four lines below it match the card: only `passwd carol` is allowed. `/usr/bin/id` is refused because no rule mentions it at all. Asking `sudo -l -U` like this is a safe way to test a rule before anyone relies on it.

`visudo -f` saved the file owned by root with mode `-rw-r-----`. sudo refuses to read a policy file that others may write to (sudoers(5)).

Had you typed an extra comma, visudo would have printed `syntax error` with the line and column and asked `What now?`. At that prompt, `e` edits the file again, `x` quits without saving, and `Q` saves the broken file anyway (visudo(8)). Pick `e` or `x`.

sudoers(5) itself warns that `!` is easy to get around when the allowed part is broad, such as `ALL` minus a few commands. It holds here because the allowed part is one program with fixed rules.

```quiz
question: "A rule allows /usr/bin/passwd followed by one wildcard pattern. Why is a pattern that must start with a letter safer than a bare *?"
choices:
  - text: "It refuses passwd with no argument, which would change root's password, and lines that start with an option such as -d"
    correct: true
    why: "* also matches nothing at all and any option; the letter class needs a name."
  - text: "Because sudo doesn't understand *"
    why: "sudo does match *; it matches too much here."
  - text: "So that only lower-case names are allowed"
    why: "[A-Za-z] allows both cases; it only rules out a missing or dash-led argument."
```

## Part 3 — The rule that never worked, and the trail sudo leaves

### The idea

A rule that sudo never reads fails silently. There is no error, just "not allowed". The cause is often the file's name, not what is written in it.

### How @includedir picks files

`@includedir /etc/sudoers.d` reads every file in the folder, in sorted order, *except* files whose names end in `~` or contain a `.` (sudoers(5); the `README` in that folder says the same). The rule exists so that an editor's backup copies (`helpdesk~`) and a package manager's leftovers (`helpdesk.dpkg-old`) are never read by accident. But it also skips a name like `backup.conf`.

```show
title: "@includedir reads /etc/sudoers.d"
text: "Step through the files sudo meets in /etc/sudoers.d, which ones it reads, and alice's file before and after the rename."
simplifies: "The files' contents are left out; sudo reads the folder's files in sorted order."
scene:
  type: tree
  nodes:
    - {id: sudoers, label: /etc/sudoers}
    - {id: inc, parent: sudoers, label: "@includedir sudoers.d/"}
    - {id: readme, parent: inc, label: README}
    - {id: bconf, parent: inc, label: backup.conf}
    - {id: backup, parent: inc, label: backup, hidden: true}
    - {id: helpdesk, parent: inc, label: helpdesk}
  from: "users-accounts-sudo Tasks 2 and 3 on srv1 (ls -l, visudo -c, sudo -l -U alice), Dec 19 run"
simulate:
  - caption: "Debian's /etc/sudoers ends by reading every file in a folder: @includedir /etc/sudoers.d. ls -l lists three files there: README, backup.conf and your helpdesk."
    mark: {inc: {text: "last line: read folder", tone: info}}
  - caption: "visudo -c, the syntax check, checks only the files sudo reads: /etc/sudoers, README and helpdesk each say parsed OK. backup.conf isn't in the list."
    mark: {sudoers: {text: parsed OK, tone: ok}, readme: {text: parsed OK, tone: ok}, helpdesk: {text: parsed OK, tone: ok}, bconf: {text: not read, tone: bad}}
  - caption: "The README Debian ships says why: files whose names end in ~ or contain a . are skipped. So sudo -l -U alice says she may run nothing, though backup.conf names her."
    mark: {bconf: {text: "skipped: has a .", tone: bad}, readme: {text: "comments only", tone: muted}}
  - caption: "mv backup.conf backup: the same rule, in a file sudo now reads. sudo -l -U alice shows (root) NOPASSWD: /usr/local/sbin/office-backup."
    add: [backup]
    mark: {bconf: {text: "renamed", tone: muted}, backup: {text: "read: alice's rule", tone: ok}}
```

**Predict.** `sudo -l -U alice` says she may run nothing, yet `/etc/sudoers.d/backup.conf` names her. Will `visudo -c` report anything wrong with that file?

**Task 3.** Find out why Alice's backup rule is ignored, and make sudo read it without changing the rule. The commands list the folder, show the rule, ask what Alice may run, rename the file (`mv`) to a name without a dot, ask again, and check the whole policy:

```bash on:srv1
ls -l /etc/sudoers.d
cat /etc/sudoers.d/backup.conf
sudo -l -U alice
mv /etc/sudoers.d/backup.conf /etc/sudoers.d/backup
sudo -l -U alice
visudo -c
```

After the rename, the second `sudo -l -U alice` shows her rule:

```text
User alice may run the following commands on srv1:
    (root) NOPASSWD: /usr/local/sbin/office-backup
```

`NOPASSWD:` means sudo skips the password for that one command.

**Task 4.** Run the backup as Alice, try a command she isn't allowed, then find the record sudo left. `su - alice` opens a shell as Alice; the next three lines run in it, and `exit` returns to root:

```bash on:srv1
su - alice
sudo /usr/local/sbin/office-backup
sudo id
```

`sudo id` stops and asks for Alice's password, so this block ends there: lines pasted after it would be typed into the password prompt. When it has answered, leave Alice's shell and read the log:

```bash on:srv1
exit
journalctl _COMM=sudo --no-pager | tail -n 5
```

`journalctl` reads the system log. `_COMM=sudo` keeps only the lines written by the program `sudo`, `--no-pager` prints them straight out, and `tail -n 5` keeps the last five.

### What happened

**The skipped file.** `visudo -c` never mentioned `backup.conf`, because it checks only the files sudo reads. After the rename, sudo read the file and Alice's rule took effect.

**The two commands.** The backup ran without a password, thanks to `NOPASSWD:`, so a script or a tired person at closing time can run it. `sudo id` asked for Alice's password and then refused, because no rule allows it: `Sorry, user alice is not allowed to execute '/usr/bin/id' as root on srv1.`

**The log.**

```text
srv1 sudo[466]:    alice : PWD=/home/alice ; USER=root ; COMMAND=/usr/local/sbin/office-backup
srv1 sudo[466]: pam_unix(sudo:session): session opened for user root(uid=0) by (uid=1000)
srv1 sudo[466]: pam_unix(sudo:session): session closed for user root
```

Read the first line field by field:

| Field | Value | Means |
|---|---|---|
| `srv1 sudo[466]` | host, program and its process number | which program wrote the line |
| `alice` | the user who ran sudo | who did it |
| `PWD=/home/alice` | the folder she was in | where she ran it from |
| `USER=root` | the target user | as whom it ran |
| `COMMAND=…` | the full command | what ran |

The two `pam_unix` lines mark the root session sudo opened for the command and closed after it; `uid=1000` is Alice's number.

Each sudo command leaves such a line in the system log, which on `srv1` is systemd's journal (the Linux logs module). A refused attempt is logged too (`alice : command not allowed ; ... COMMAND=/usr/bin/id`), which is how you'd notice someone probing for commands. With `su`, the log would only have said that alice became root.

```quiz
question: "A rule in a file in /etc/sudoers.d is ignored, though visudo -c reports no error. What do you check first?"
choices:
  - text: "The file's name: @includedir skips names that contain a dot or end in ~"
    correct: true
    why: "Files with a . or ending in ~ are skipped on purpose, silently."
  - text: "Whether the server has been rebooted since the file was added"
    why: "sudo reads the policy every time it runs; there is nothing to restart."
  - text: "Nothing: visudo -c would have reported a file sudo can't use"
    why: "visudo -c checks only the files sudo reads, so a skipped file is never checked."
```

## Summary

- su gives a whole shell and needs the target user's password. sudo runs one command, asks for your own password, and logs who ran what.
- A sudo rule says who may run what, as whom, and on which host.
- You made Carol a full administrator by adding her to the sudo group, without touching the policy.
- You wrote a rule that lets the helpdesk reset a named user's password and nothing else, and tested it without running anything.
- sudo compares the full path of the command and its arguments with the rule, so the pattern must rule out a missing argument and options.
- visudo checks the syntax before it saves, so a typo can't lock everyone out of root.
- sudo skips files in its drop-in folder whose names contain a dot or end in ~, without an error. Renaming Alice's file made her rule work.
- You found Alice's command in the journal, with her name, the folder and the full command.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| su | Starts a shell as another user, with that user's password | Two ways to become someone else |
| sudo | Runs one command as another user, if the policy allows it | Two ways to become someone else |
| Policy | The rules in the sudoers file and the files it includes | The policy: /etc/sudoers |
| Rule | One line: who, where, as whom, and which commands | The policy: /etc/sudoers |
| Drop-in file | A separate policy file in the included folder | The policy: /etc/sudoers |
| visudo | The editor command that checks the policy before saving it | visudo: never break sudo |
| PAM | The library that runs the password and account checks | Two ways to become someone else |
| Secure path | The only list of folders sudo searches for a command | Part 1 |
| Wildcard | A pattern in a rule that matches many arguments | Part 2 |
| NOPASSWD | The tag that skips the password for a rule's commands | Part 3 |

## Verify

```console
labctl check users-accounts-sudo
```

## Security lens

- Some commands allowed by sudo are a root shell in disguise: an editor (`:!sh` in vim), `less`, `find -exec`, `tar` with its checkpoint actions. Allow programs that can't start other programs, or use `sudoedit` for editing.
- A `NOPASSWD` rule on a script is a rule on everything the script does, so the script and the folder it is in must be writable only by root. Notice it: `ls -l /usr/local/sbin/office-backup`.
- Notice abuse: `journalctl _COMM=sudo` shows every command and every refusal, with the user's name.
- Membership in `sudo` is full root. Review it with `getent group sudo`, and remove people with `gpasswd -d`.
- Stop the lock-out: always edit with `visudo`, and keep a second root session open while you change the policy.

## Further consideration

1. The helpdesk rule allows `passwd carol`, so the helpdesk can also take over carol's account, and carol is a full administrator. How would you keep administrators out of the helpdesk's reach?
2. One `/etc/sudoers` copied to every server can use the host field (`ALL` today). When would that be better than a separate file per server, and when worse?

## Reference

- [sudo(8)](https://man7.org/linux/man-pages/man8/sudo.8.html): running one command as another user with your own password, `-l` and `-U`, and logging (Concepts, Parts 1 and 3)
- [sudoers(5)](https://man7.org/linux/man-pages/man5/sudoers.5.html): the rule format, `Defaults` (`env_reset`, `mail_badpass`, `secure_path`, `use_pty`) and the security reasons for each (Command environment; use_pty, on by default from sudo 1.9.14), wildcards, the `passwd [A-Za-z]*, !/usr/bin/passwd *root*` example, the warning about `!`, `NOPASSWD` and `@includedir` skipping names with `.` or `~` (Parts 1 to 3)
- [visudo(8)](https://man7.org/linux/man-pages/man8/visudo.8.html): editing with a syntax check, `-f`, `-c` and the `What now?` choices (Concepts, Part 2)
- [su(1)](https://man7.org/linux/man-pages/man1/su.1.html) and [pam_rootok(8)](https://man7.org/linux/man-pages/man8/pam_rootok.8.html): su asks for the target's password, except for root (Concepts)
- srv1's `/etc/sudoers.d/README`: the file-name rule, as Debian ships it (Part 3)
- [journalctl(1)](https://man7.org/linux/man-pages/man1/journalctl.1.html): selecting the journal's lines by `_COMM` (Part 3)
- [sudo.ws, A Brief History of Sudo](https://www.sudo.ws/about/history/): Coggeshall and Spencer around 1980 at the State University of New York at Buffalo, the 1991 Root Group version, Todd C. Miller's informal maintenance at the University of Colorado Boulder, his 1994 release and his maintenance today (Introduction)
