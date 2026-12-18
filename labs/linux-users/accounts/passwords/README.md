# Passwords, ageing and locking

## Before you start

- `users-accounts-passwd-shadow`: the fields of `/etc/passwd` and `/etc/shadow`, `useradd`. This lab works on the accounts that lab made and changed, so do it first.

## Scenario

Three jobs on `srv1` today:

- Carol's account from lab `users-accounts-passwd-shadow` has no password yet, so she can't log in.
- The office's policy says passwords last 90 days.
- Bob Okafor starts six months of leave today.

In this lab you read the password field of `/etc/shadow` and give Carol a first password she must replace. You set the 90-day policy for Alice and for every new account. Then you shut Bob's account so that no login works while he is away.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

**What's real here.** `srv1` is a container that runs the real Debian 13 account tools, so every command and output is the real thing. Nobody logs in to it over the network, though: you test logins with `su` from root's terminal, which runs the same account checks a login does. `srv1` has no Secure Shell (SSH) keys set up, so the key login in Part 3 is drawn on a card, not run; module 32 sets keys up.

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

yescrypt is deliberately slow and needs a lot of memory, so each guess costs an attacker real time.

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

### Ageing: the dates in /etc/shadow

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

`root` is `L` because its field 2 is `*`: on this image nobody can log in as root with a password. That is why lab `users-accounts-sudo` uses `sudo`. `carol` is `L` because her field 2 is `!`: no password yet. `backupd`, a system account, has no ageing at all, so every number is `-1`.

The card shows what a password login does with the hash.

```show
title: "How a login checks a password"
text: "Step through a password check: the system never compares passwords, only hashes made with the same salt."
simplifies: "Pluggable Authentication Modules (PAM, the library that checks logins) has several modules and a delay after a failure; they are left out. The hash is shortened."
stage:
  nodes:
    user: {at: [60, 120], icon: "🧑", label: "carol"}
    login: {at: [260, 120], kind: server, label: "login (pam_unix)"}
    shadow: {at: [460, 120], icon: "📄", label: "/etc/shadow"}
  links:
    - user-login
    - login-shadow
tables:
  "the comparison":
    columns: [item, value]
    rows: []
simulate:
  - caption: "carol types her password. It goes no further than the login program."
    send: [{from: user, to: login, label: "Carol-2026", color: "#1c7ed6"}]
  - caption: "The login program reads carol's line from /etc/shadow: the method, the salt and the stored result."
    send: [{from: shadow, to: login, label: "$y$j9T$salt$result", color: "#1c7ed6"}]
    tables: {"the comparison": {set: [[stored, "$y$ … salt … result"]]}}
  - caption: "It hashes what carol typed with the same method and salt. Equal results mean the same password."
    tables: {"the comparison": {set: [[stored, "$y$ … salt … result"], [typed, "$y$ … salt … result"]]}}
    ports: {login:user: {text: "match", tone: ok}}
  - caption: "Then it reads field 3. A 0 there means the password has expired by order: carol must choose a new one before she gets a shell. That is what Task 1 sets up."
    tables: {"the comparison": {set: [["field 3", "0: change now"]]}}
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
- `chage -l` lists the ageing fields as dates.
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

A password that never changes stays useful to anyone who ever learned it. Ageing puts an end date on it, in three pieces:

- After the **maximum age** the user must change it.
- A **warning** comes first, some days before.
- A **minimum age** stops someone from changing it and straight back again.

### How the dates work

Every number counts from field 3, the last change. Take alice: her last change was day 20802 (15 December 2026). With a maximum of 90, her password expires on day 20892, 15 March 2027. With a warning of 14, the warnings start on 1 March.

`chage` changes one account. `/etc/login.defs` sets the starting values for accounts made afterwards.

```show
title: "alice's password over time"
text: "Step along alice's calendar after the policy is set: change, minimum age, warning, expiry."
simplifies: "The inactive period after expiry (field 7) is not set here, so it is not drawn."
stage:
  nodes:
    change: {at: [40, 120], icon: "🔑", label: "Dec 15: changed"}
    min: {at: [200, 120], icon: "⏳", label: "Dec 16: may change"}
    warn: {at: [360, 120], icon: "⚠", label: "Mar 1: warnings"}
    exp: {at: [520, 120], icon: "⛔", label: "Mar 15: expires"}
  links:
    - change-min
    - min-warn
    - warn-exp
tables:
  "alice's fields":
    columns: [field, value]
    rows:
      - ["3 last change", "20802"]
simulate:
  - caption: "Day 20802: alice's password was set. Every other date counts from here."
  - caption: "Minimum age 1: she can't change it again until the next day."
    send: [{from: change, to: min, label: "+1 day", color: "#1c7ed6"}]
    tables: {"alice's fields": {set: [["4 minimum", "1"]]}}
  - caption: "Warning 14: each login in the last 14 days says the password will expire."
    send: [{from: min, to: warn, label: "+75 days", color: "#e8590c"}]
    tables: {"alice's fields": {set: [["6 warning", "14"]]}}
  - caption: "Maximum 90: on day 20892 the password expires and the next login must change it. 1 + 75 + 14 = 90 days after the change."
    send: [{from: warn, to: exp, label: "+14 days", color: "#c92a2a"}]
    tables: {"alice's fields": {set: [["5 maximum", "90"]]}}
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

The edit to `/etc/login.defs` changed nothing that already exists. bob and carol still show 99999 days, about 274 years: the "never" of shadow. Only `useradd` reads those lines, when it makes an account. Applying a new policy to existing accounts means one `chage` per account, which is a short loop (module 33).

Forced changes are not the whole story. The National Institute of Standards and Technology (NIST) Special Publication (SP) 800-63B is the United States government's digital identity guidance. It advises against making users change passwords on a schedule, and asks for a change when there is evidence of compromise. Ageing is still how Linux enforces a policy when one is required.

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
text: "Step through two logins for bob, one with a password and one with an SSH key, against each switch."
simplifies: "Both logins are drawn going through the same PAM account check; the SSH daemon's own settings are left out."
stage:
  nodes:
    pw: {at: [60, 60], icon: "🔑", label: "password login"}
    key: {at: [60, 200], icon: "🗝", label: "SSH key login"}
    auth: {at: [280, 60], kind: server, label: "password check"}
    acct: {at: [280, 200], kind: server, label: "account check"}
    shell: {at: [480, 130], icon: "💻", label: "bob's shell"}
  links:
    - pw-auth
    - auth-acct
    - key-acct
    - acct-shell
tables:
  "bob's switches":
    columns: [switch, state]
    rows: []
simulate:
  - caption: "Only the password locked: the password login fails at the password check, because !$y$... matches nothing."
    send: [{from: pw, to: auth, label: "password", color: "#1c7ed6"}]
    ports: {auth:pw: {text: "no match", tone: bad}}
    tables: {"bob's switches": {set: [["password locked", "yes"], ["account expired", "no"]]}}
  - caption: "A key login never asks for the password, so it goes straight to the account check, which passes. Bob is in: the lock alone didn't stop him."
    send: [{from: key, to: acct, label: "key accepted", color: "#1c7ed6"}, {from: acct, to: shell, label: "ok", color: "#e8590c", at: 0.5}]
  - caption: "Expire the account too: the account check reads field 8 and refuses every login, with a key or without."
    send: [{from: key, to: acct, label: "key accepted", color: "#1c7ed6"}]
    ports: {acct:key: {text: "account expired", tone: bad}}
    tables: {"bob's switches": {set: [["password locked", "yes"], ["account expired", "yes (day 1)"]]}}
  - caption: "The result: with both switches on, no login reaches bob's shell. Nothing was deleted, so undoing both switches brings his account back as it was. Task 4 sets both."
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

1. Bob's account expired, but a cron job he set up still runs under his name. Does account expiry stop it? What would you check to find out (module 27)?
2. NIST advises against scheduled password changes. What might make users choose weaker passwords when they are forced to change them often?

## Reference

- [shadow(5)](https://man7.org/linux/man-pages/man5/shadow.5.html): field 2 with `!` and `*`, fields 3 to 8 in days since 1970, 0 forcing a change, and why an expiry of 0 is avoided (Concepts, Parts 1 to 3)
- [usermod(8)](https://manpages.debian.org/trixie/passwd/usermod.8.en.html): `-L` and the advice to set the expiry date to 1 to lock the whole account (Part 3)
- [crypt(5)](https://man7.org/linux/man-pages/man5/crypt.5.html): the `$y$` yescrypt format, salts and why hashing is slow on purpose (Concepts)
- [passwd(1)](https://man7.org/linux/man-pages/man1/passwd.1.html): `-S` status letters, `-l` and `-u`, `-e`, and that locking doesn't stop key logins (Parts 1 and 3)
- [chage(1)](https://man7.org/linux/man-pages/man1/chage.1.html): `-l`, `-d`, `-m`, `-M`, `-W` and `-E` (Parts 1 to 3)
- [chpasswd(8)](https://man7.org/linux/man-pages/man8/chpasswd.8.html): setting passwords from `name:password` lines (Part 1)
- [login.defs(5)](https://manpages.debian.org/trixie/login.defs/login.defs.5.en.html): `PASS_MAX_DAYS`, `PASS_MIN_DAYS`, `PASS_WARN_AGE` apply to accounts made afterwards (Part 2)
- [pam_unix(8)](https://man7.org/linux/man-pages/man8/pam_unix.8.html): the account check that refuses expired accounts and forces expired passwords to be changed (Part 3)
- [NIST SP 800-63B](https://pages.nist.gov/800-63-4/sp800-63b.html): the guidance against periodic password changes (Part 2)
