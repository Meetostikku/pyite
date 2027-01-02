# Passwords, aging and locking

## Introduction

**What it is, and the problem it solves.** A server has to check your password at every login, yet anyone who steals a copy of its files must not learn it. So Linux never stores the password itself. It stores a **hash**, a one-way scrambled form of it, and compares hashes at login. Around that sit two more jobs this lab covers: giving a password a lifetime, and shutting an account without deleting it.

**Where it came from.** The salt, and the slowness on purpose, are older than Linux: Robert Morris and Ken Thompson added both to Unix in 1979, and the module primer `users-primer` tells that story.

The method they arrived at is now called traditional DES, after the Data Encryption Standard it was built on. crypt(5) calls it the original hashing method from Unix V7, and says it uses only the first 8 characters of a password and a 12-bit salt, and should be used only for hashes that must work on an old system that supports nothing else ([crypt(5)](https://manpages.debian.org/trixie/libcrypt-dev/crypt.5.en.html)).

**Where it's used today.** Openwall lists yescrypt, a method that makes every guess slow and memory-hungry, as the default for new hashes on Debian 11 and later ([Openwall, yescrypt](https://www.openwall.com/yescrypt/)); the Concepts below explain it.

**Where this lab fits.** This is the second lab of the series `users-accounts`. It picks up the accounts that `users-accounts-passwd-shadow` made, and `users-accounts-lockout` builds on its password field next.

## Before you start

- `users-accounts-passwd-shadow`: the fields of `/etc/passwd` and `/etc/shadow`, `useradd`. This lab works on the accounts that lab made and changed, so do it first. It also uses the user identifier (UID), the number the kernel knows an account by.

## Scenario

Three jobs on `srv1` today:

- Carol's account from lab `users-accounts-passwd-shadow` has no password yet, so she can't log in.
- The office's policy says passwords last 90 days.
- Bob Okafor starts six months of leave today.

In this lab you read the password field of `/etc/shadow` and give Carol a first password she must replace. You set the 90-day policy for Alice and for every new account. Then you shut Bob's account so that no login works while he is away.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

**What's real here.** `srv1` is a container that runs the real Debian 13 account tools, so every command and output is the real thing. Nobody logs in to it over the network, though: you test logins with `su` from root's terminal, which runs the same account checks a login does. `srv1` has no Secure Shell (SSH) keys set up, so the key login in Part 3 is drawn on a card, not run; the Linux security module sets keys up.

## Concepts for this lab

### What the system stores instead of your password

`srv1` never stores a password. It stores a **hash** of it.

A hash is the output of a one-way function: easy to compute from the password, practically impossible to turn back into it. Before hashing, the system mixes in a **salt**, a random string chosen when the password is set. The salt is stored next to the hash.

At login, the system hashes what you typed with the same salt and compares the two results. Equal results mean the right password.

Why go to this trouble? A thief who copies `/etc/shadow` gets only hashes. To find a password, they have to guess, hash each guess, and look for a match. The salt makes the same password hash differently on every account. So one guess can't be tested against every account at once (crypt(5)).

A hash in `/etc/shadow` looks like `$y$j9T$JMopqXhf...$suy42tud...`. The parts are separated by `$` (crypt(5)):

| Part | Example | Meaning |
|---|---|---|
| method | `y` | yescrypt |
| cost settings | `j9T` | how much work and memory each hash takes |
| salt | `JMopqXhf...` | the random string |
| result | `suy42tud...` | the hash itself |

yescrypt is deliberately slow and needs a lot of memory, so each guess costs an attacker real time. The idea is shared: crypt(5) says most of today's methods are "deliberately engineered to be slow", using many rounds to raise the cost of each guess ([crypt(5)](https://manpages.debian.org/trixie/libcrypt-dev/crypt.5.en.html)). Both the salt and the slowness go back to early Unix (see Introduction).

The salt has a limit worth knowing. It "does not increase the task of finding any individual password", wrote Robert Morris and Ken Thompson, who added it to Unix. It multiplies the work of testing one guess against many accounts, and makes it impractical to prepare a dictionary of ready-made hashes in advance ([Morris and Thompson, 1979](https://wolfram.schneider.org/bsd/7thEdManVol2/password/password.pdf)).

**Why yescrypt.** crypt(5) describes yescrypt as a scheme "designed by Solar Designer", based on Colin Percival's scrypt, and marks it "Recommended for new hashes". Besides time, yescrypt uses memory. Openwall, which publishes it, says its changes "additionally slow down GPUs and to a lesser extent FPGAs and ASICs": graphics processing units, field-programmable gate arrays and application-specific integrated circuits, the hardware an attacker would buy to guess faster ([Openwall, yescrypt](https://www.openwall.com/yescrypt/)).

Openwall lists it as the default on Debian 11 and later ([Openwall, yescrypt](https://www.openwall.com/yescrypt/)). crypt(5) gives yescrypt a processing cost setting, from 1 to 11, that also adjusts how much memory each hash takes.

<details class="deeper"><summary>Going deeper: the worry about special hardware is older than yescrypt</summary>

Morris and Thompson also saw special hardware coming: fast DES chips were already on sale, so they changed one of the algorithm's internal tables to make those chips useless for guessing ([Morris and Thompson, 1979](https://wolfram.schneider.org/bsd/7thEdManVol2/password/password.pdf)). yescrypt answers the same worry today.

</details>

### What else the password field can say

The second field of `/etc/shadow` doesn't always hold a hash (shadow(5)):

| Field 2 | Meaning | Example on srv1 |
|---|---|---|
| `$y$...` | a password: the hash | `alice` |
| `!` or `*` alone | no password has been set; password logins are impossible | `carol` (`!`), `root` (`*`) |
| `!$y$...` | a password that has been **locked**: the `!` makes the hash match nothing, and removing it gives the old password back | none yet |
| empty | no password is needed at all: never leave it so | none |

`passwd -S NAME` (status) sums the field up in a letter or two (passwd(1)):

- `P`: a usable password.
- `L`: locked, or no password set.
- `NP`: no password needed.

### Aging: the dates in /etc/shadow

A password can be given a lifetime. Fields 3 to 8 of `/etc/shadow` hold it, and the day fields count **days since 1 January 1970**:

| # | Field | Meaning |
|---|---|---|
| 3 | last change | the day the password was last changed; `0` means "must change at next login" |
| 4 | minimum age | days before the user may change it again |
| 5 | maximum age | days after which it must be changed |
| 6 | warning | days of warning before it expires |
| 7 | inactive | days after expiry during which the old password still allows a change |
| 8 | account expiry | the day the whole account stops working, whatever the password |

`chage -l NAME` prints these as dates, and `chage` (change age) sets each one (chage(1)).

New accounts take fields 4 to 6 from `PASS_MIN_DAYS`, `PASS_MAX_DAYS` and `PASS_WARN_AGE` in `/etc/login.defs`. Changing that file later doesn't touch accounts that already exist (login.defs(5)).

## Part 1 — A first password

### The idea

An administrator who sets someone's password knows it. The fix: give a temporary password and make it expire at once. The first login then forces the user to choose their own, one nobody else has seen.

### See it

First, look at where each account stands. The `for` loop runs `passwd -S` once for each name in the list, with `$u` standing for the current name:

```bash on:srv1
for u in root alice bob carol backupd; do passwd -S $u; done
```

```text
root L 2026-11-23 0 99999 7 -1
alice P 2026-12-15 0 99999 7 -1
bob P 2026-12-15 0 99999 7 -1
carol L 2026-12-15 0 99999 7 -1
backupd L 2026-12-15 -1 -1 -1 -1
```

Read `alice`'s line from left to right:

| Value | Meaning |
|---|---|
| `alice` | the account |
| `P` | a usable password |
| `2026-12-15` | the last change, field 3, as a date |
| `0` | minimum age: she may change it any day |
| `99999` | maximum age, in days: in practice, never |
| `7` | warning days |
| `-1` | inactive days: `-1` means "not set" |

`root` is `L` because its field 2 is `*`: on this image nobody can log in as root with a password. That is why lab `users-accounts-sudo` uses `sudo`. `carol` is `L` because her field 2 is `!`: no password yet. `backupd`, a system account, has no aging at all, so every number is `-1`.

The card shows what a password login does with the hash.

```show
title: "How a login checks a password"
text: "Step through su checking carol's password after Task 1: the system never compares passwords, only hashes made with the same salt."
simplifies: "The other modules of PAM (the login library, explained in Part 3) and its delay after a failure are left out. The hash is cut short; the salt is the part between the third and fourth $."
scene:
  type: ladder
  parties: [{carol: carol}, {login: "login (pam_unix)"}, {shadow: /etc/shadow}]
  from: "users-accounts-passwords Task 1 (getent shadow, a Dec 19 run); users-accounts-groups Task 3"
simulate:
  - caption: "carol types her password, Carol-2026, the one Task 1 gives her. It goes no further than the login program."
    send: [{from: carol, to: login, label: "password: Carol-2026"}]
  - caption: "The password module (pam_unix) reads carol's line from /etc/shadow: the method ($y$, yescrypt), the cost (j9T), the salt and the stored result."
    send:
      - from: login
        to: shadow
        label: "read carol's line"
      - from: shadow
        to: login
        label: "$y$j9T$cLBqvBdCW6c/…$8OzTlr2a…"
        at: 0.8
        pdu: {proto: /etc/shadow line, name: carol, method: "$y$ (yescrypt)", salt: "cLBqvBdCW6c/TTM8K33y81", "last change": "0", maximum: "99999"}
        new: [salt]
  - caption: "It hashes what carol typed with the same method and salt. The results are equal, so the password is right."
    mark: {login: {text: "same result: match", tone: ok}}
  - caption: "Then it reads the last-change date (field 3). A 0 there means the password has expired by order: carol must choose a new one before she gets a shell. Lab users-accounts-groups shows this message at her first login."
    mark: {login: {text: "must change (field 3: 0)", tone: warn}}
    send: [{from: login, to: carol, label: "You are required to change your password"}]
```

**Predict.** After `chage -d 0 carol`, what will `chage -l carol` say under "Password expires"?

**Task 1.** Give Carol the temporary password `Carol-2026`, then make it expire so she must choose her own at her next login.

`passwd carol` stops and asks for the new password twice, and shows nothing as you type. So it gets a block of its own: lines pasted while `passwd` is waiting would be taken as the password instead of running as commands.

```bash on:srv1
passwd carol
```

When `passwd` has finished, run the rest:

```bash on:srv1
chage -d 0 carol
chage -l carol
getent shadow carol | cut -d: -f1,3-
```

- `chage -d 0` sets field 3, the last change (`-d` for day), to 0.
- `chage -l` lists the aging fields as dates.
- `getent shadow carol` prints her shadow line, and `cut -d: -f1,3-` keeps field 1 and fields 3 onwards. That leaves out the hash, which you don't need on screen.

### What happened

```text
Last password change					: password must be changed
Password expires					: password must be changed
...
carol:0:0:99999:7:::
```

`passwd` wrote a yescrypt hash into field 2. `chage -d 0` set field 3 to day 0. shadow(5) gives 0 a special meaning: the user must change the password at the next login, before anything else. Lab `users-accounts-groups` shows it happening.

Read the last line field by field: `carol`, last change `0`, minimum `0`, maximum `99999`, warning `7`, then three empty fields (inactive, account expiry, and a reserved one).

`passwd -e carol` does the same as `chage -d 0` in one step. Because `passwd` asks interactively, scripts that make many accounts use `chpasswd` instead, which reads `name:password` lines.

```quiz
question: "Two accounts have the same password. Why do their hashes in /etc/shadow differ?"
choices:
  - text: "Each hash is made with its own random salt"
    correct: true
    why: "The salt is stored next to the result and mixed into the hash, so equal passwords give different hashes."
  - text: "The hash includes the user's name"
    why: "yescrypt hashes the password with the salt only; the salt is what makes them differ."
  - text: "One of them is locked"
    why: "A locked hash starts with !; the rest of it is unchanged."
```

## Part 2 — Passwords with a lifetime

### The idea

A password that never changes stays useful to anyone who ever learned it. Aging puts an end date on it, in three pieces:

- After the **maximum age** the user must change it.
- A **warning** comes first, some days before.
- A **minimum age** stops someone from changing it and straight back again.

### How the dates work

Every number counts from field 3, the last change. Take alice: her last change was day 20802 (15 December 2026). With a maximum of 90, her password expires on day 20892, 15 March 2027. With a warning of 14, the warnings start on 1 March.

`chage` changes one account. `/etc/login.defs` sets the starting values for accounts made afterwards.

```show
title: "alice's password over time"
text: "Step along alice's calendar after Task 2: changed, may change again, warnings, expiry."
simplifies: "The inactive period after expiry (field 7) is not set here, so it isn't drawn. Day numbers count from 1 January 1970."
scene:
  type: lanes
  lanes: [{change: "may she change?"}, {login: "a login says"}]
  slots: [{d20802: "Dec 15, 2026 · 20802"}, {d20803: "Dec 16, 2026 · 20803"}, {d20878: "Mar 01, 2027 · 20878"}, {d20892: "Mar 15, 2027 · 20892"}]
  from: "users-accounts-passwords Task 2 (chage -l alice); dates from a python3 run"
simulate:
  - caption: "Last change (field 3): alice's password was last changed on day 20802, 15 December 2026. Every other date counts from here."
    pins: {now: d20802}
    mark: {change.d20802: {text: "no: wait 1 day", tone: warn}, login.d20802: {text: ok, tone: ok}}
  - caption: "Minimum wait of 1 day (minimum age, field 4): from the next day she may change it again."
    pins: {now: d20803}
    mark: {change.d20803: {text: "yes", tone: ok}, login.d20803: {text: ok, tone: ok}}
  - caption: "Warning time of 14 days (field 6): from 14 days before expiry, day 20878, each login warns that the password will expire."
    pins: {now: d20878}
    mark: {change.d20878: {text: "yes", tone: ok}, login.d20878: {text: "14-day warning", tone: warn}}
  - caption: "Longest life of 90 days (maximum age, field 5): on day 20892, 15 March 2027, the password expires, and the next login must change it. chage -l prints this date as Password expires."
    pins: {now: d20892}
    mark: {change.d20892: {text: "yes", tone: ok}, login.d20892: {text: must change it, tone: bad}}
```

**Predict.** If you change `PASS_MAX_DAYS` in `/etc/login.defs` to 90, will `chage -l bob` show 90 afterwards?

**Task 2.** Give alice's password a minimum age of 1 day, a maximum of 90 and a warning 14 days ahead. `-m` sets the minimum (field 4), `-M` the maximum (field 5) and `-W` the warning (field 6):

```bash on:srv1
chage -m 1 -M 90 -W 14 alice
chage -l alice
```

**Task 3.** Make 90 days the maximum for every account made from now on. Open `/etc/login.defs` in an editor (`nano` or `vim`, series lab `shell-text-editing`) and change the number on the `PASS_MAX_DAYS` line. Then check. `grep -E '^PASS_'` prints every line that starts with `PASS_`:

```bash on:srv1
grep -E '^PASS_' /etc/login.defs
```

### What happened

```text
Password expires					: Mar 15, 2027
Minimum number of days between password change		: 1
Maximum number of days between password change		: 90
Number of days of warning before password expires	: 14
```

`chage` wrote fields 4, 5 and 6 of alice's line. It also worked out the expiry from field 3 and printed it: 20802 + 90 = 20892, 15 March 2027.

The edit to `/etc/login.defs` changed nothing that already exists. bob and carol still show 99999 days, about 274 years: the "never" of shadow. Only `useradd` reads those lines, when it makes an account. Applying a new policy to existing accounts means one `chage` per account, which is a short loop (the Bash scripting module).

Forced changes are not the whole story. The National Institute of Standards and Technology (NIST) Special Publication (SP) 800-63B is the United States government's digital identity guidance. It says verifiers "SHALL NOT require subscribers to change passwords periodically", and must force a change when there is evidence of compromise ([NIST SP 800-63B §3.1.1.2](https://pages.nist.gov/800-63-4/sp800-63b.html)). Aging is still how Linux enforces a policy when one is required.

```quiz
question: "You set PASS_MAX_DAYS 90 in /etc/login.defs. Which accounts get 90 days?"
choices:
  - text: "Only accounts made after the change"
    correct: true
    why: "useradd copies the value into field 5 when it makes an account; existing lines are not touched."
  - text: "Every account, at its next login"
    why: "Logins read /etc/shadow, not /etc/login.defs."
  - text: "Every account at once"
    why: "Nothing rewrites existing shadow lines; chage does that one account at a time."
```

## Part 3 — Closing an account without deleting it

### The idea

Bob is coming back, so his account, files and groups must stay. Only logging in must stop. Linux has two separate switches for that, and they don't stop the same things.

### Two locks

A login passes two checks, both run by **Pluggable Authentication Modules (PAM)**, the library every login program uses:

1. The **password check**: is the password right? A login with an SSH key skips this one, because the key proves who you are instead.
2. The **account check**: may this account log in at all today? Every login goes through it, whatever the method.

Each switch acts on one check:

| Switch | Command | Changes | Stops |
|---|---|---|---|
| lock the password | `passwd -l bob` or `usermod -L bob` | puts `!` in front of the hash | logins that check a password |
| expire the account | `chage -E 1 bob` or `usermod -e 1 bob` | field 8, the expiry day | every login through PAM's account check, whatever the method |

So a locked password leaves other ways in. A Secure Shell (SSH) key in `~/.ssh/authorized_keys` doesn't use the password, so locking alone doesn't stop it (passwd(1) says so). An expired account is refused by PAM's account check, which runs for key logins too.

That is why usermod(8) advises setting the expiry to day 1, 2 January 1970, to shut an account completely. Why not day 0? shadow(5) warns that some programs read 0 as "never expires".

```show
title: "Which switch stops which login"
text: "Step through two logins for bob, one that checks his password and one that skips it, against each switch."
simplifies: "alice's logins ran under script(1), which typed Bob-2026 at the Password: prompt. root's su skips the password check the way an SSH key login does; srv1 has no SSH keys, so no key login is shown. Run with Tasks 1 to 3 done."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-accounts-passwords on srv1, shadow-utils and util-linux su, Debian 13 (run Dec 21)"}
  - type: table
tables:
  "bob's logins":
    columns: [login, no switch, password locked, both switches]
    rows:
      - ["password typed (alice)", "", "", ""]
      - ["no password (root)", "", "", ""]
simulate:
  - caption: "No switch yet: alice runs su - bob and types his password. The password check passes, then the account check, and id runs as bob."
    run:
      cmd: "su alice -c 'su - bob -c id'"
      out: |
        Password: 
        uid=1001(bob) gid=1001(bob) groups=1001(bob)
      hl: {"uid=1001(bob)": ok}
    tables: {"bob's logins": {set: [["password typed (alice)", "gets in", "", ""]]}}
    mark: {"bob's logins": {"password typed (alice)": {no switch: ok}}}
  - caption: "Lock the password (passwd -l). The same password now matches nothing, so the password check refuses it."
    run:
      cmd: "passwd -l bob; su alice -c 'su - bob -c id'"
      out: |
        passwd: password changed.
        Password: 
        su: Authentication failure
      hl: {"su: Authentication failure": bad}
    tables: {"bob's logins": {set: [["password typed (alice)", "gets in", "refused", ""]]}}
    mark: {"bob's logins": {"password typed (alice)": {password locked: bad}}}
  - caption: "But root's su never asks for bob's password, so it skips the password check, as an SSH key login does. The account check passes: the lock alone didn't stop this way in."
    run:
      cmd: su - bob -c id
      out: "uid=1001(bob) gid=1001(bob) groups=1001(bob)"
      hl: {"uid=1001(bob)": warn}
    tables: {"bob's logins": {set: [["no password (root)", "", "gets in", ""]]}}
    mark: {"bob's logins": {"no password (root)": {password locked: warn}}}
  - caption: "Expire the account too (chage -E 1): field 8 says it ended on 2 January 1970. Now the account check refuses even root's su, which needs no password."
    run:
      cmd: "chage -E 1 bob; chage -l bob | grep 'Account expires'; su - bob -c id"
      out: |
        Account expires						: Jan 02, 1970
        Your account has expired; please contact your system administrator.
        su: Authentication failure
      hl: {"Your account has expired": bad}
    tables: {"bob's logins": {set: [["no password (root)", "", "gets in", "refused: expired"]]}}
    mark: {"bob's logins": {"no password (root)": {both switches: bad}}}
  - caption: "The password login stays refused. With both switches on, no login reaches bob's shell. Nothing was deleted, so undoing both brings his account back as it was. Task 4 sets both."
    run:
      cmd: "su alice -c 'su - bob -c id'"
      out: |
        Password: 
        su: Authentication failure
      hl: {"su: Authentication failure": bad}
    tables: {"bob's logins": {set: [["password typed (alice)", "gets in", "refused", "refused"]]}}
    mark: {"bob's logins": {"password typed (alice)": {both switches: bad}}}
```

**Predict.** After `passwd -l bob`, what will the start of his shadow field 2 look like, and what would `passwd -u bob` bring back?

**Task 4.** Lock Bob's password and expire his account, then read both back:

```bash on:srv1
passwd -l bob
chage -E 1 bob
passwd -S bob
chage -l bob | grep 'Account expires'
getent shadow bob | cut -d: -f1,8
```

- `passwd -l` locks the password.
- `chage -E 1` sets field 8, the account expiry (`-E`), to day 1.
- `passwd -S bob` shows the status letter.
- `chage -l bob | grep 'Account expires'` keeps only the expiry line of the listing.
- `cut -d: -f1,8` keeps the name and field 8.

### What happened

```text
bob L 2026-12-15 0 99999 7 -1
Account expires						: Jan 02, 1970
bob:1
```

Each line answers one command:

- `L`: the password is locked. The hash is still there, behind a `!`.
- `Jan 02, 1970`: day 1. The account expired long ago, so every PAM account check refuses it. As root, `su - bob` now prints `Your account has expired; please contact your system administrator.`
- `bob:1`: field 8 holds the 1 you wrote.

Nothing was deleted: his files, his groups and his user identifier (UID) are untouched. When Bob returns, `passwd -u bob` removes the `!` and gives him back his old password, and `chage -E -1 bob` removes the expiry.

```quiz
question: "Bob has an SSH key on srv1. Which change alone stops him logging in?"
choices:
  - text: "Expiring the account with chage -E 1"
    correct: true
    why: "The account check runs for every login method, key logins included."
  - text: "Locking the password with passwd -l"
    why: "A key login never checks the password, so a ! in front of the hash doesn't affect it."
  - text: "Changing his password to a random one"
    why: "Same as locking: the key doesn't use the password."
```

## Summary

- The system stores a salted hash, never the password. At login it hashes what was typed with the same salt and compares.
- The salt makes equal passwords look different, and a slow method makes each guess cost time.
- The password field can also say locked, no password set, or no password needed. An empty field is never safe.
- You gave Carol a temporary password and set her last change to day 0, so her first login must replace it.
- Aging counts days from the last change: a minimum, a maximum and a warning. You set all three for Alice.
- The defaults for new accounts are read only when an account is made. Changing them leaves existing accounts as they were.
- Locking a password stops only logins that check a password. Expiring the account stops every login that passes PAM's account check, SSH keys included.
- You did both for Bob without deleting anything, so both can be undone when he returns.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hash | The output of a one-way function, stored instead of the password | What the system stores instead of your password |
| Salt | A random string mixed in before hashing and stored next to the hash | What the system stores instead of your password |
| yescrypt | The hashing method Debian uses, slow and heavy on memory by design | What the system stores instead of your password |
| Locked password | A hash with a ! in front, which no password can match | What else the password field can say |
| Minimum age | Days before the user may change the password again | Aging: the dates in /etc/shadow |
| Maximum age | Days after which the password must be changed | Aging: the dates in /etc/shadow |
| Account expiry | The day the whole account stops working, whatever the password | Aging: the dates in /etc/shadow |
| PAM | The library every login program uses to run its checks | Part 3 |
| Password check | Is the password right? A key login skips it | Part 3 |
| Account check | May this account log in at all today? Every login goes through it | Part 3 |

## Verify

```console
labctl check users-accounts-passwords
```

## Security lens

- A copied `/etc/shadow` lets an attacker guess passwords offline, at their own pace. yescrypt makes each guess slow; a strong password makes the guesses many. Keep the file `-rw-r----- root shadow` and its backups as safe.
- An empty field 2 means no password at all. Notice it: `awk -F: '$2 == ""' /etc/shadow` should print nothing.
- Locking only the password leaves key logins open. Notice it: look for `~/.ssh/authorized_keys` in the homes of locked accounts. Stop it: expire the account too.
- A temporary password that never expires becomes permanent. `chage -d 0` makes the first login replace it.

## Further consideration

1. Bob's account expired, but a cron job he set up still runs under his name. Does account expiry stop it? What would you check to find out? (The systemd module covers scheduled jobs.)
2. NIST advises against scheduled password changes. What might make users choose weaker passwords when they are forced to change them often?

## Reference

- [shadow(5)](https://man7.org/linux/man-pages/man5/shadow.5.html): field 2 with `!` and `*`, fields 3 to 8 in days since 1970, 0 forcing a change, and why an expiry of 0 is avoided (Concepts, Parts 1 to 3)
- [usermod(8)](https://manpages.debian.org/trixie/passwd/usermod.8.en.html): `-L` and the advice to set the expiry date to 1 to lock the whole account (Part 3)
- [crypt(5)](https://man7.org/linux/man-pages/man5/crypt.5.html) ([Debian 13 copy](https://manpages.debian.org/trixie/libcrypt-dev/crypt.5.en.html)): the `$y$` yescrypt format, salts, why hashing is slow on purpose, yescrypt by Solar Designer and "Recommended for new hashes", its cost setting from 1 to 11, traditional DES's 8-character and 12-bit-salt limits (Introduction, Concepts)
- Robert Morris and Ken Thompson, ["Password Security: A Case History"](https://wolfram.schneider.org/bsd/7thEdManVol2/password/password.pdf), Communications of the ACM 22(11), November 1979, [doi:10.1145/359168.359172](https://doi.org/10.1145/359168.359172) (read in the copy from the 7th Edition Unix manual): one-way storage, the slower scramble, the 12-bit salt and what it does and doesn't do, and the change against DES chips (Improvements to the First Approach) (Concepts, Going deeper: the worry about special hardware)
- [Openwall, yescrypt](https://www.openwall.com/yescrypt/): built on scrypt, slowing down GPUs and to a lesser extent other hardware, the default on Debian 11 and later (Introduction, Concepts)
- [passwd(1)](https://man7.org/linux/man-pages/man1/passwd.1.html): `-S` status letters, `-l` and `-u`, `-e`, and that locking doesn't stop key logins (Parts 1 and 3)
- [chage(1)](https://man7.org/linux/man-pages/man1/chage.1.html): `-l`, `-d`, `-m`, `-M`, `-W` and `-E` (Parts 1 to 3)
- [chpasswd(8)](https://man7.org/linux/man-pages/man8/chpasswd.8.html): setting passwords from `name:password` lines (Part 1)
- [login.defs(5)](https://manpages.debian.org/trixie/login.defs/login.defs.5.en.html): `PASS_MAX_DAYS`, `PASS_MIN_DAYS`, `PASS_WARN_AGE` apply to accounts made afterwards (Part 2)
- [pam_unix(8)](https://man7.org/linux/man-pages/man8/pam_unix.8.html): the account check that refuses expired accounts and forces expired passwords to be changed (Part 3)
- [NIST SP 800-63B](https://pages.nist.gov/800-63-4/sp800-63b.html): the guidance against periodic password changes (Part 2)
