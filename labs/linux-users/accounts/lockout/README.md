# Password quality and account lockout

## Introduction

**What it is, and the problem it solves.** A password stops nobody if it can be guessed. Someone can guess in two ways: offline, against a stolen copy of the hashes, as fast as their own computer allows, or online, one login attempt after another. Linux answers each with a module of Pluggable Authentication Modules (PAM), the library that login programs hand their checks to: one refuses weak passwords when they are chosen, and the other counts wrong passwords and locks the account for a while.

**Where it came from.** The worry is as old as Unix passwords: the primer `users-primer` tells how Robert Morris and Ken Thompson found, in 1979, that most real passwords were short strings or dictionary words. Each of the two modules this lab uses, pam_pwquality and pam_faillock, has an older relative that Linux-PAM has since dropped. Linux-PAM 1.4.0 added pam_faillock as a module "for locking after multiple auth failures", and in the same release stopped building the older counters, pam_tally and pam_tally2, by default. Release 1.5.0 removed them, saying "use pam_faillock instead", and removed the old quality module pam_cracklib as well, naming pam_pwquality as one of its two replacements ([Linux-PAM NEWS](https://github.com/linux-pam/linux-pam/blob/master/NEWS)).

**Where it's used today.** United States guidance for digital identity, the National Institute of Standards and Technology (NIST) Special Publication (SP) 800-63B, requires exactly this kind of limit on consecutive failed logins, and the Concepts below compare its numbers with the office's.

**Where this lab fits.** This is the third lab of the series `users-accounts`. It works on the accounts and passwords of `users-accounts-passwords`, and `users-accounts-groups` comes next. The reading `users-reading-pam` explains PAM itself in more depth.

## Before you start

- `users-accounts-passwords`: hashes in `/etc/shadow`, aging, and locking an account by hand. This lab works on the same accounts, so do it first.
- `users-reading-pam`: Pluggable Authentication Modules (PAM), its four stacks and its control words, in more depth than here.

## Scenario

The office's new security policy reached IT this morning. Two of its lines are about passwords:

1. A new password has at least 12 characters, from at least 3 of the 4 kinds (lower case, upper case, digits, symbols), and is not a dictionary word.
2. Four wrong passwords in a row lock the account for 20 minutes.

`srv1` enforces neither yet. You turn on the quality check and write the first line into its settings, then count failed logins and write the second. Before lunch the first help-desk ticket arrives: Alice Ng has locked herself out.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

**What's real here.** The PAM modules, their files and the `faillock` and `pwscore` tools are Debian 13's own. The wrong passwords come from `su`, which runs the same authentication stack as a console or Secure Shell (SSH) login. Your terminal is root's, and root's `su` asks for no password, so you first become alice or dave.

## Concepts for this lab

### Two defenses against one attack

Someone who wants into alice's account without her password must guess it, in one of two ways:

- **Offline**, from a stolen copy of `/etc/shadow`: they hash guesses on their own computer as fast as it allows (lab `users-accounts-passwords`). Nothing on `srv1` slows them down. Only a password that isn't among the likely guesses helps.
- **Online**, at a login prompt: every guess is a real login, so the server can count them and stop the guesser after a few.

Linux has a PAM module for each. **pam_pwquality** acts when a password is *chosen* and refuses weak ones. **pam_faillock** acts when a password is *used*: it counts wrong ones and locks the account.

A how-to that edits pam_tally2 or pam_cracklib lines describes modules that current Linux-PAM no longer has (see Introduction).

### Debian's shared stacks, and who writes them

A login program hands the checking to PAM, which runs a **stack** of modules from `/etc/pam.d/<program>`, top to bottom (pam.conf(5)). Debian keeps the shared part in `common-auth`, `common-account`, `common-password` and `common-session`, which the files for `su`, `login`, `sshd`, `passwd` and `sudo` include.

Each line has a type (`auth`, `account`, `password` or `session`), a **control**, and a module with its arguments. The controls you meet here (pam.conf(5)):

| Control | Meaning |
|---|---|
| `required` | must succeed; on failure the stack still runs on, and fails at the end |
| `requisite` | must succeed; on failure the stack stops at once |
| `[success=N default=ignore]` | on success, jump over the next N lines; otherwise carry on |
| `[default=die]` | whatever the module returns, stop and fail |

Debian writes the `common-*` files with **pam-auth-update** (pam-auth-update(8)). A package that brings a module also brings a **profile** in `/usr/share/pam-configs/`, which says which lines the module adds and in what order. `pam-auth-update --enable NAME` turns a profile on and writes the files again.

You may also edit them by hand. pam-auth-update then sees the added lines, treats the files as locally modified and stops changing them, unless you give `--force`. `--force` saves your version with a `.pam-old` suffix and overwrites it.

### pam_pwquality and pwquality.conf

When someone runs `passwd`, the `password` stack runs. **pam_pwquality** sits in front of `pam_unix`: it asks for the new password, checks it, asks again to confirm it, then hands it on (pam_pwquality(8)). `pam_unix` takes it through `use_authtok`, without asking a third time, and writes the hash.

The checks include a dictionary word (cracklib's word list in `/var/cache/cracklib`), the user's own name, a palindrome, a password too like the old one, and too short. Settings live in `/etc/security/pwquality.conf` and in `*.conf` files in `/etc/security/pwquality.conf.d/`, read in name order, the last one winning (pwquality.conf(5)):

| Setting | Meaning | Default |
|---|---|---|
| `minlen` | the shortest length accepted; never below 6 | 8 |
| `minclass` | how many of the 4 classes must appear | 0 (off) |
| `dictcheck` | refuse a password based on a dictionary word | 1 (on) |
| `enforcing` | refuse a failing password; 0 only warns | 1 (on) |
| `enforce_for_root` | refuse root too | off: root is warned, then may go on |

**pwscore** runs the same checks on a password it reads from its input. It prints the reason a password fails, or a score from 0 to 100, and exits non-zero on a failure (pwscore(1)). It stores nothing, so it is the safe way to try a policy.

### pam_faillock and faillock.conf

**pam_faillock** keeps a file per user in `/run/faillock/`, one record per failed login (pam_faillock(8)). It is called at up to three points:

| Line | Runs | Does |
|---|---|---|
| `auth required pam_faillock.so preauth` | before the password is asked | refuses if the account is locked |
| `auth [default=die] pam_faillock.so authfail` | only after a wrong password | adds a record; enough of them lock the account |
| `account required pam_faillock.so` | after a successful `auth` | clears the user's records, so only failures **in a row** count |

The settings live in `/etc/security/faillock.conf` (faillock.conf(5)):

| Setting | Meaning | Default |
|---|---|---|
| `deny` | how many failures in a row lock the account | 3 |
| `fail_interval` | the window, in seconds, the failures must fall into | 900 (15 minutes) |
| `unlock_time` | seconds until the lock lifts by itself; 0: only an administrator can lift it | 600 (10 minutes) |
| `even_deny_root` | lock root too | off |
| `root_unlock_time` | root's own lock time; setting it turns `even_deny_root` on | `unlock_time` |

**Why root is spared.** Anyone who knows a user name can lock that account by guessing badly on purpose. If that worked on root, one person at a prompt could keep every administrator out. So by default root's failures never lock root (pam_faillock(8)). `even_deny_root` changes that; `root_unlock_time` keeps root's lock short. On `srv1` the question is moot for logins: root's password field is `*`, so no guess can ever be right.

**How many tries is right?** Here a lock trades one risk for another. In this lesson's own reasoning, the fewer tries before a lock, the fewer guesses an attacker gets, and the easier it is to lock a real user out.

United States guidance sets only an upper bound: NIST SP 800-63B §3.2.2 says a verifier must limit consecutive failed attempts on one account to no more than 100, says agencies may set lower limits, and allows other techniques to make it less likely that an attacker locks the legitimate user out ([NIST SP 800-63B §3.2.2](https://pages.nist.gov/800-63-4/sp800-63b.html)). NIST says it chose 100 to balance the likelihood of a correct guess against the potential need for account recovery. The office's 4, and Debian's default of 3, sit far below that ceiling.

`faillock --user NAME` lists one user's records, and `faillock --user NAME --reset` clears them, which lifts a lock (faillock(8)).

## Part 1 — Refuse weak passwords

### The idea

People pick passwords they can remember, often words, and guessers try words first. The cheapest moment to stop one is when it is chosen.

### See it

The card is a real run on `srv1`: dave offers `sunshine` before and after Task 1, then root does.

```show
title: "passwd before and after pam_pwquality"
text: "Step through three passwd runs: dave without pam_pwquality, dave with it, and root with it."
simplifies: "The answers were typed by a small program on a terminal of its own; no password was changed, because each run ended at Retype with a different answer or Ctrl-C. Blank prompt lines are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-accounts-lockout, libpam-pwquality 1.4.5 on Debian 13 (run Dec 25)"}
simulate:
  - caption: "Before Task 1, only pam_unix's obscure check looks at the new password. It lets sunshine through and asks dave to retype it."
    run:
      cmd: "runuser -u dave -- passwd"
      out: |
        Changing password for dave.
        Current password:
        New password:
        Retype new password:
      hl: {"Retype new password:": warn}
  - caption: "Task 1 turns the pwquality profile on. pam-auth-update puts pam_pwquality first, and pam_unix gains use_authtok: it takes the password pam_pwquality asked for."
    run:
      cmd: "pam-auth-update --enable pwquality; grep -E '^password' /etc/pam.d/common-password"
      out: |
        password	requisite			pam_pwquality.so retry=3
        password	[success=1 default=ignore]	pam_unix.so obscure use_authtok try_first_pass yescrypt
        password	requisite			pam_deny.so
        password	required			pam_permit.so
      hl: {"pam_pwquality.so retry=3": ok, "use_authtok": info}
  - caption: "Now the same word is refused, with the reason. retry=3 gives dave another go at once instead of ending passwd."
    run:
      cmd: "runuser -u dave -- passwd"
      out: |
        Changing password for dave.
        Current password:
        New password:
        BAD PASSWORD: The password fails the dictionary check - it is based on a dictionary word
        New password:
      hl: {"BAD PASSWORD": bad}
  - caption: "Root gets the same message, but then the Retype prompt: without enforce_for_root, root is only warned and may keep the weak password."
    run:
      cmd: "passwd dave"
      out: |
        New password:
        BAD PASSWORD: The password fails the dictionary check - it is based on a dictionary word
        Retype new password:
      hl: {"Retype new password:": warn}
```

**Predict.** dave must give his current password before any new one. Which module asks for it, pam_pwquality or pam_unix?

**Task 1.** Turn on Debian's pwquality profile, then read the password stack:

```bash on:srv1
cat /usr/share/pam-configs/pwquality
pam-auth-update --enable pwquality
grep -E '^password' /etc/pam.d/common-password
```

- The profile says where the module goes: `Password-Type: Primary`, the block of modules that decide, with a `Priority` that places it among the other profiles, and the line itself, `requisite pam_pwquality.so retry=3`.
- `--enable pwquality` turns the profile on and writes the `common-*` files again.
- `grep -E '^password'` prints only the lines that start with `password`, skipping the comments.

Now try a dictionary word as dave. Become dave, run `passwd`, give his current password `Dave-2026`, then offer `sunshine`:

```bash on:srv1
su - dave
passwd
```

Press **Ctrl-C** at the next prompt, then `exit` to be root again.

### What happened

```text
password	requisite			pam_pwquality.so retry=3
password	[success=1 default=ignore]	pam_unix.so obscure use_authtok try_first_pass yescrypt
...
Changing password for dave.
Current password:
New password:
BAD PASSWORD: The password fails the dictionary check - it is based on a dictionary word
New password:
```

- `Current password:` comes from `pam_unix`, which asks a user for the old password before a new one may be chosen (pam_unix(8)). Root is never asked, as the card shows.
- `New password:` is pam_pwquality's prompt. `sunshine` is a word in cracklib's list, so the dictionary check refuses it.
- `requisite` would end the stack on a failure, but `retry=3` from the profile lets pam_pwquality ask up to three times first. Only a password that passes goes on to `pam_unix`, which writes the hash.

pam-auth-update also added `use_authtok` and `try_first_pass` to `pam_unix`'s line, so it takes the password pam_pwquality collected. A quality module below `pam_unix` would check a password already stored.

```quiz
question: "pam_pwquality is enabled, yet root sets a dictionary word as dave's password and it is saved. Why?"
choices:
  - text: "Without enforce_for_root, root is only warned"
    correct: true
    why: "pwquality.conf(5): root gets the message but may go on, unless enforce_for_root is set."
  - text: "root's passwd skips the password stack"
    why: "It runs the same stack; Part 1's card shows pam_pwquality checking root's choice and warning."
  - text: "The dictionary check only applies at login"
    why: "pam_pwquality runs in the password stack, when a password is changed; logins don't check quality."
```

## Part 2 — The office's password policy

### The idea

The defaults refuse dictionary words and anything under 8 characters. The office wants more: 12 characters and 3 kinds. Two settings say exactly that, `minlen = 12` and `minclass = 3`.

<details class="deeper"><summary>Going deeper: what US guidance says about class rules</summary>

Not everyone agrees with class rules. The United States National Institute of Standards and Technology (NIST) guidance on passwords, Special Publication (SP) 800-63B §3.1.1.2, asks for at least 15 characters when a password is the only factor, a check against a blocklist of common and compromised passwords, and no composition rules such as a mix of classes. The office's policy is older than that; as the administrator you enforce the policy you are given, and you can point out the difference.

NIST gives its reason in Appendix A, "Strength of Passwords": research has shown that "users respond in very predictable ways" to composition rules. Its example is a base word that grows one predictable change per rule, such as "Password1" when an upper-case letter and a digit are required. The same appendix calls length "a primary factor in characterizing password strength" ([NIST SP 800-63B, Appendix A](https://pages.nist.gov/800-63-4/sp800-63b.html)).

</details>

Where to write them? `pwquality.conf` belongs to the package, which may ship a new one in an upgrade. A file of your own in `pwquality.conf.d/` keeps the office's policy apart, and it is read after the main file, so its values win.

The card scores the same four passwords with the defaults and with the office's file, as Task 2 does.

```show
title: "Four passwords, two policies"
text: "Step through pwscore's answers for the same four passwords, before and after office.conf."
simplifies: "pwscore's two-line failure messages are cut to their reason. A score is printed only for a password that passes; it is out of 100 and depends on minlen, so the two columns' numbers don't compare."
scene: {type: table, from: "users-accounts-lockout, pwscore from libpwquality-tools 1.4.5 (run Dec 25)"}
tables:
  "pwscore says":
    columns: [password, length, classes, defaults, office policy]
    rows:
      - [sunshine, "8", "1", "", ""]
      - [lanternmoss42, "13", "2", "", ""]
      - [Ln7-moss, "8", "4", "", ""]
      - [Lantern-moss-42, "15", "4", "", ""]
simulate:
  - caption: "With the defaults (minlen 8, no class rule), only the dictionary word fails. Ln7-moss, at exactly 8 characters, scores 37."
    tables: {"pwscore says": {set: [[sunshine, "8", "1", dictionary word, ""], [lanternmoss42, "13", "2", "81", ""], [Ln7-moss, "8", "4", "37", ""], [Lantern-moss-42, "15", "4", "100", ""]]}}
    mark: {"pwscore says": {sunshine: {defaults: bad}, lanternmoss42: {defaults: ok}, Ln7-moss: {defaults: ok}, Lantern-moss-42: {defaults: ok}}}
  - caption: "minlen = 12 refuses the two 8-character passwords. Each check runs in turn, so sunshine now fails on length before the dictionary is read."
    tables: {"pwscore says": {set: [[sunshine, "8", "1", dictionary word, shorter than 12], [Ln7-moss, "8", "4", "37", shorter than 12]]}}
    mark: {"pwscore says": {sunshine: {office policy: bad}, Ln7-moss: {office policy: bad}}}
  - caption: "minclass = 3 refuses lanternmoss42: 13 characters, but only lower case and digits."
    tables: {"pwscore says": {set: [[lanternmoss42, "13", "2", "81", less than 3 classes]]}}
    mark: {"pwscore says": {lanternmoss42: {office policy: bad}}}
  - caption: "Lantern-moss-42 passes both rules and scores 59. Only one of the four meets the office's policy."
    tables: {"pwscore says": {set: [[Lantern-moss-42, "15", "4", "100", "59"]]}}
    mark: {"pwscore says": {Lantern-moss-42: {office policy: ok}}}
```

**Predict.** `lanternmoss42` is 13 characters long. Will the policy accept it?

**Task 2.** Write the policy into a file of its own, then score four passwords. Debian ships no `pwquality.conf.d` folder, so make it first. Edit the file with `nano` or `vim` (series lab `shell-text-editing`), or write it at once:

```bash on:srv1
mkdir -p /etc/security/pwquality.conf.d
printf 'minlen = 12\nminclass = 3\n' > /etc/security/pwquality.conf.d/office.conf
for p in sunshine lanternmoss42 Ln7-moss Lantern-moss-42; do printf '%-16s ' "$p"; printf '%s\n' "$p" | pwscore; done
```

- `printf 'a\nb\n' > FILE` writes two lines into the file.
- The `for` loop runs once per password, with `$p` standing for it. The first `printf` prints the password in a 16-character column; the second sends it to `pwscore`, which reads the password from its input.

### What happened

```text
sunshine         Password quality check failed:
 The password is shorter than 12 characters
lanternmoss42    Password quality check failed:
 The password contains less than 3 character classes
Ln7-moss         Password quality check failed:
 The password is shorter than 12 characters
Lantern-moss-42  59
```

`pwscore` read `pwquality.conf` and then `office.conf`, and the policy now refuses three of the four. `passwd` reads the same files, so dave's next `passwd` refuses them too. A run with `Ln7-moss`, then `lanternmoss42`, then his old password used all three tries and ended with `passwd: Have exhausted maximum number of retries for service` and `passwd: password unchanged`. The third answer was refused as `The password is the same as the old one`.

Note what didn't change: dave's existing password `Dave-2026` is 9 characters, and it still works. Quality checks run only when a password is chosen. To bring old passwords under a new policy, make users change them, with `chage -d 0` from lab `users-accounts-passwords`.

```quiz
question: "Why put the policy in /etc/security/pwquality.conf.d/office.conf rather than edit pwquality.conf?"
choices:
  - text: "It keeps the office's settings apart from the package's file, and it is read after it, so its values win"
    correct: true
    why: "pwquality.conf(5): files in pwquality.conf.d are read after the main file, and the last value read takes effect."
  - text: "pwquality.conf is ignored once the folder exists"
    why: "Both are read: the main file first, then the folder's files in name order."
  - text: "pam_pwquality only reads the folder"
    why: "It reads pwquality.conf too; the folder adds to it."
```

## Part 3 — Count failures in the right places

### The idea

A counter must see every wrong password, and a lock must be checked before the password is. So pam_faillock goes around `pam_unix` in `common-auth`: `preauth` above, `authfail` below, and one number in `pam_unix`'s line changes with it.

### How the jumps work

Debian's stack starts as three lines:

```text
auth	[success=1 default=ignore]	pam_unix.so nullok
auth	requisite			pam_deny.so
auth	required			pam_permit.so
```

A right password makes `pam_unix` jump one line, over `pam_deny`, to `pam_permit`. A wrong one carries on into `pam_deny`, and `requisite` stops the stack: refused. Adding `authfail` right under `pam_unix` puts one more line between it and `pam_permit`. The jump must grow to `success=2`, or a right password lands on `pam_deny`.

The card follows three logins through the new stack: a wrong password, a right one, and a right one with the jump left at 1. Each result is from a real run.

```show
title: "Three logins through common-auth"
text: "Step through each line as PAM runs it, for alice's su dave after Task 3."
simplifies: "The lines before the Primary block (none on srv1) and the account stack's pam_faillock line are left out. The third login used a copy of the file with success=1, put back right after."
scene: {type: table, from: "users-accounts-lockout, libpam-modules 1.7.0 on Debian 13 (run Dec 25)"}
tables:
  "common-auth":
    columns: [line, control, module, what it did]
    rows:
      - ["1", required, faillock preauth, ""]
      - ["2", "[success=2 default=ignore]", pam_unix, ""]
      - ["3", "[default=die]", faillock authfail, ""]
      - ["4", requisite, pam_deny, ""]
      - ["5", required, pam_permit, ""]
simulate:
  - caption: "A wrong password. preauth finds dave not locked and passes. pam_unix fails; default=ignore goes on to line 3."
    tables: {"common-auth": {set: [["1", required, faillock preauth, not locked], ["2", "[success=2 default=ignore]", pam_unix, wrong password]]}}
    mark: {"common-auth": {"1": ok, "2": warn}}
  - caption: "authfail writes a record in /run/faillock/dave, and die ends the stack. alice sees su: Permission denied."
    tables: {"common-auth": {set: [["3", "[default=die]", faillock authfail, "record 1 written, die"]]}}
    mark: {"common-auth": {"3": bad, "4": muted, "5": muted}}
  - caption: "The right password. pam_unix succeeds and jumps 2 lines, over authfail and pam_deny, to pam_permit. su prints LOGGED-IN, and the account stack clears dave's records."
    tables: {"common-auth": {set: [["2", "[success=2 default=ignore]", pam_unix, "ok: jump 2"], ["3", "[default=die]", faillock authfail, skipped], ["4", requisite, pam_deny, skipped], ["5", required, pam_permit, "ok: logged in"]]}}
    mark: {"common-auth": {"2": ok, "3": muted, "4": muted, "5": ok}}
  - caption: "The classic mistake: authfail added but the jump left at 1. The right password now jumps onto authfail, and die refuses it: su: Authentication failure. Root's su still works, through pam_rootok in /etc/pam.d/su."
    tables: {"common-auth": {set: [["2", "[success=1 default=ignore]", pam_unix, "ok: jump 1"], ["3", "[default=die]", faillock authfail, "lands here: die"], ["4", requisite, pam_deny, ""], ["5", required, pam_permit, ""]]}}
    mark: {"common-auth": {"2": warn, "3": bad}}
```

**Predict.** If you add the two lines but leave `success=1`, who can still use `su` to reach dave?

**Task 3.** Keep a root terminal open the whole time: a mistake in `common-auth` can refuse every login, and your open root shell is how you mend it. Open `/etc/pam.d/common-auth` in an editor and change the Primary block to these four lines, leaving the comments and `pam_permit` as they are:

```text
auth	required			pam_faillock.so preauth
auth	[success=2 default=ignore]	pam_unix.so nullok
auth	[default=die]			pam_faillock.so authfail
auth	requisite			pam_deny.so
```

Then add the line that clears a user's records after a good login, at the top of the account stack, and read both stacks back:

```bash on:srv1
sed -i '0,/^account/s//account\trequired\t\t\tpam_faillock.so\naccount/' /etc/pam.d/common-account
grep -E '^auth' /etc/pam.d/common-auth
grep -E '^account' /etc/pam.d/common-account
```

- `0,/^account/` limits the `sed` change to the lines up to the first one that starts with `account`.
- `s//…/` replaces that `account` with the new line, a newline (`\n`) and `account` again, so the new line goes in above it. `\t` is a tab.

Now test it. Become alice, then try `su - dave` three times with a wrong password and once with `Dave-2026`, and read dave's records as root:

```bash on:srv1
su - alice
```

```bash on:srv1
faillock --user dave
```

### What happened

```text
Password:
su: Permission denied
...
The account is locked due to 3 failed logins.
(10 minutes left to unlock)
Password:
su: Authentication failure
```

```text
dave:
When                Type  Source                                           Valid
2026-12-26 01:35:22 TTY   /dev/pts/1                                           V
2026-12-26 01:35:25 TTY   /dev/pts/1                                           V
2026-12-26 01:35:28 TTY   /dev/pts/1                                           V
```

With the defaults (`deny = 3`), the third wrong password locked dave and his right one was refused:

- `su: Permission denied` is what a wrong password now prints: `authfail`'s `die` ends the stack with its own answer, not `pam_unix`'s `Authentication failure`.
- `The account is locked due to 3 failed logins.` comes from `preauth`, before the password prompt. It still shows the password prompt, then refuses whatever is typed.
- In `faillock`'s list, **When** is the time of each failure. **Type** `TTY` and **Source** `/dev/pts/1` say it came from a terminal; a network login would show `RHOST` and an address. **Valid** `V` means the record still counts, inside `fail_interval`.

The journal says the same from the server's side: `pam_faillock(su:auth): Consecutive login failures for user dave account temporarily locked`. Run **Unlock dave** in the **Tests** panel before Part 4.

<details class="deeper"><summary>Going deeper: pam-auth-update after a hand edit</summary>

`pam-auth-update` now leaves these files alone. Running `pam-auth-update --enable pwquality` again printed `Local modifications to /etc/pam.d/common-*, not updating.` That protects your edit, and it means later profiles won't be added until you merge them by hand or use `--force` (and redo this edit).

</details>

```quiz
question: "You add preauth and authfail around pam_unix but leave [success=1 default=ignore]. What happens to a right password?"
choices:
  - text: "pam_unix jumps one line, onto authfail, and [default=die] fails the login"
    correct: true
    why: "The jump counts lines. authfail is now the next line, so a success lands on it, it records a failure, and die stops the stack."
  - text: "Nothing changes: PAM finds pam_permit by name"
    why: "Jumps count lines, never names; that is why every added line in the block needs the count adjusted."
  - text: "The right password still works, but isn't counted"
    why: "The run in Part 3's card shows the right password refused."
```

## Part 4 — How many, and for how long

### The idea

Debian's defaults lock after 3 failures for 10 minutes. The office chose 4 and 20 minutes: one more chance for a tired typist, and a longer pause for a guesser. A guesser who knows the rule gets 4 tries per 20 minutes, under 300 a day for each account, where an offline guesser tries as fast as their hardware allows. The numbers come from the same example in pam_faillock(8).

`fail_interval` stays at 900 seconds.

The card is the run of Task 4 on `srv1`: three wrong passwords and the right one, then four wrong ones and the right one.

```show
title: "dave's records with deny = 4"
text: "Step through two rounds of wrong passwords and watch the record count against deny."
simplifies: "Each attempt was alice's su dave, answered by a program. The su: Permission denied lines and the password prompts are summed up in the result column."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-accounts-lockout, libpam-modules 1.7.0 on Debian 13 (run Dec 25)"}
  - type: table
tables:
  "/run/faillock/dave":
    columns: [round, wrong passwords, records, right password]
    rows:
      - ["1", "", "", ""]
      - ["2", "", "", ""]
simulate:
  - caption: "Round 1: three wrong passwords. faillock --user dave lists three valid records, one fewer than deny."
    run:
      cmd: "faillock --user dave"
      out: |
        dave:
        When                Type  Source                                           Valid
        2026-12-26 01:40:37 TTY   /dev/pts/1                                           V
        2026-12-26 01:40:40 TTY   /dev/pts/1                                           V
        2026-12-26 01:40:44 TTY   /dev/pts/1                                           V
      hl: {"01:40:44": warn}
    tables: {"/run/faillock/dave": {set: [["1", "3", "3", ""]]}}
    mark: {"/run/faillock/dave": {"1": warn}}
  - caption: "The right password gets in, and the account stack's pam_faillock line clears the records: the list is empty again."
    run:
      cmd: "faillock --user dave"
      out: |
        dave:
        When                Type  Source                                           Valid
      hl: {"Valid": ok}
    tables: {"/run/faillock/dave": {set: [["1", "3", "3, then 0", logged in]]}}
    mark: {"/run/faillock/dave": {"1": ok}}
  - caption: "Round 2: four wrong passwords. The fourth reaches deny, and the right password is refused with the time left: unlock_time is 1200 seconds."
    run:
      cmd: ""
      out: |
        The account is locked due to 4 failed logins.
        (20 minutes left to unlock)
        Password:
        su: Authentication failure
      hl: {"(20 minutes left to unlock)": bad}
    tables: {"/run/faillock/dave": {set: [["2", "4", "4", "refused: locked"]]}}
    mark: {"/run/faillock/dave": {"2": bad}}
```

**Predict.** With `deny = 4`, will three wrong passwords and then the right one let dave in?

**Task 4.** Set `deny = 4` and `unlock_time = 1200` in `/etc/security/faillock.conf`. Each option is listed there with its default in a comment (`# deny = 3`): remove the `#` and change the number, in an editor. Then print the lines that are set:

```bash on:srv1
grep -Ev '^[[:space:]]*(#|$)' /etc/security/faillock.conf
```

`grep -Ev` prints the lines that don't match: here, comments (`#` after any spaces) and empty lines. Then run **Four wrong passwords for dave, then his right one** in the **Tests** panel, and **Unlock dave** after it.

### What happened

```text
deny = 4
unlock_time = 1200
```

Three wrong passwords left dave able to log in; the fourth locked him, so `deny = 4` means what the office's policy says.

<details class="deeper"><summary>Going deeper: "after deny" or "more than deny"?</summary>

The run settles the question the manuals word two ways (lesson `users-reading-pam`): on this system the lock comes *with* the `deny`-th failure. Three wrong passwords left dave able to log in; the fourth locked him. faillock.conf(5) says access is denied when failures "exceed" `deny`, but pam_faillock(8)'s own example with `deny=4` locks "after 4 consecutive failed logins", which is what you saw. When a policy says "four", test it, as here.

</details>

The right password in the card's round 1 mattered too. It cleared the three records, so the next round started from zero. Without the `account required pam_faillock.so` line (or `authsucc`), the records would stay until they aged out of `fail_interval`, so failures with a good login between them would still add up (pam_faillock(8)).

`(20 minutes left to unlock)` is `unlock_time` counting down. After it, dave may log in again without anyone's help (faillock.conf(5)).

```quiz
question: "deny = 4 and unlock_time = 1200. dave mistypes twice, logs in, then mistypes three more times. Is he locked?"
choices:
  - text: "No: the good login cleared his records, so he has three in a row"
    correct: true
    why: "The account-stack call clears the records after a successful auth, so only failures in a row count."
  - text: "Yes: five failures inside fail_interval"
    why: "That would be true without the account line (or authsucc), which is what makes the count consecutive."
  - text: "Yes, for 20 minutes after the good login"
    why: "A good login while not locked is just a login; it doesn't start a lock."
```

## Part 5 — The help-desk ticket

### The idea

A lock catches real people too. A good help desk reads the records before clearing them: when the failures were and where they came from tell a user who mistyped from someone guessing at her account.

The card is the ticket as it ran on `srv1`, after four wrong passwords from dave's shell.

```show
title: "Working alice's ticket"
text: "Step through the help desk's commands: records, journal, the refused password, the reset, the login."
simplifies: "dave's su was answered by a small program on a terminal of its own. The journal lines are cut to their message: the time, host and process number, and the empty logname= and rhost= fields, are left out, and only the lock's lines are kept."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-accounts-lockout, libpam-modules 1.7.0 on Debian 13 (run Dec 25)"}
simulate:
  - caption: "Her records: four failures in 11 seconds, all from one terminal, /dev/pts/1. That is someone typing on srv1, not a guesser across the network."
    run:
      cmd: "faillock --user alice"
      out: |
        alice:
        When                Type  Source                                           Valid
        2026-12-26 01:41:11 TTY   /dev/pts/1                                           V
        2026-12-26 01:41:15 TTY   /dev/pts/1                                           V
        2026-12-26 01:41:18 TTY   /dev/pts/1                                           V
        2026-12-26 01:41:22 TTY   /dev/pts/1                                           V
      hl: {"/dev/pts/1": info}
  - caption: "The journal says who was typing: ruser=dave. su - uses the PAM service su-l, and pam_faillock wrote when it locked her."
    run:
      cmd: "journalctl -t su --no-pager | grep -E 'alice|faillock' | tail"
      out: |
        pam_unix(su-l:auth): authentication failure; uid=1003 euid=0 tty=/dev/pts/1 ruser=dave user=alice
        pam_faillock(su-l:auth): Consecutive login failures for user alice account temporarily locked
        FAILED SU (to alice) dave on pts/1
      hl: {"ruser=dave": warn, "temporarily locked": bad}
  - caption: "Her right password, Alice-2026, is refused while the lock holds."
    run:
      cmd: "runuser -u dave -- su - alice -c 'echo LOGGED-IN'"
      out: |
        The account is locked due to 4 failed logins.
        (20 minutes left to unlock)
        Password:
        su: Authentication failure
      hl: {"(20 minutes left to unlock)": bad}
  - caption: "The reset clears her records, and the list is empty."
    run:
      cmd: "faillock --user alice --reset; faillock --user alice"
      out: |
        alice:
        When                Type  Source                                           Valid
      hl: {"Valid": ok}
  - caption: "The same password works at once. The ticket is closed, with a note: the failures came from dave's session, which is worth a word with dave."
    run:
      cmd: "runuser -u dave -- su - alice -c 'echo LOGGED-IN'"
      out: |
        Password:
        LOGGED-IN
      hl: {"LOGGED-IN": ok}
```

**Task 5.** The ticket says: *"Alice can't log in since this morning; she says she is sure of her password."* First reproduce her morning: as dave, try `su - alice` four times with a wrong password. Then work the ticket as root: read her records, check the journal for the lock, confirm her right password is refused, and unlock her.

```bash on:srv1
su - dave
```

```bash on:srv1
faillock --user alice
journalctl -t su --no-pager | grep -E 'alice|faillock' | tail
faillock --user alice --reset
faillock --user alice
```

- `journalctl -t su` shows only the messages `su` and its PAM modules wrote (the tag `su`).
- `grep -E 'alice|faillock'` keeps lines that name alice or pam_faillock; `tail` keeps the last ten.
- `--reset` clears alice's records, and the second `faillock` shows the empty list.

### What happened

`faillock --user alice` answered *how many and when*; the journal answered *from where and by whom* (`ruser=dave`, the user who ran `su`). Together they tell a mistyped password from an attack. Four failures in 11 seconds from another user's session is worth a question to dave, not only an unlock.

`--reset` empties `/run/faillock/alice`, so `preauth` no longer sees a lock. Waiting out the 20 minutes, or a reboot, would also have cleared it.

## Summary

- An offline guesser works on a stolen copy of the hashes, so only a strong password helps. An online guesser can be counted and stopped.
- pam_pwquality checks a password when it is chosen. You turned it on with pam-auth-update and saw it refuse a dictionary word.
- You wrote the office's policy (12 characters, 3 kinds) into a file of its own and tested it with pwscore, which stores nothing.
- A new policy doesn't touch passwords that already exist, and root is only warned unless you enforce it for root too.
- pam_faillock goes around the password check: once before it, to refuse a locked account, and once after it, to record a failure. The jump count must grow with the added line.
- The line in the account stack clears the records after a good login, so only failures in a row count.
- You set 4 failures and 20 minutes, and proved that three wrong passwords don't lock Dave and the fourth does.
- Before you unlock a user, read the records and the journal: they show when the failures happened and where they came from.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Offline guessing | Testing guesses against a stolen copy of the hashes | Two defenses against one attack |
| Online guessing | Testing guesses at a login prompt, where the server can count them | Two defenses against one attack |
| Stack | The PAM modules a program runs, top to bottom | Debian's shared stacks, and who writes them |
| Control | The word or brackets that say how a module's result counts | Debian's shared stacks, and who writes them |
| Profile | A package's description of the PAM lines its module adds | Debian's shared stacks, and who writes them |
| Character class | One of the 4 kinds: lower case, upper case, digits, symbols | pam_pwquality and pwquality.conf |
| pwscore | A tool that tests a password against the policy without storing it | pam_pwquality and pwquality.conf |
| Failure record | One entry per failed login in a user's faillock file | pam_faillock and faillock.conf |
| Fail interval | The window the failures must fall into to count | pam_faillock and faillock.conf |
| Unlock time | How long until a lock lifts by itself | pam_faillock and faillock.conf |
| Jump count | How many lines a successful module skips | Part 3 |

## Verify

```console
labctl check users-accounts-lockout
```

## Security lens

- A lock is also a weapon: anyone who knows a user name can lock it out, four guesses every 20 minutes. Notice it: `faillock --user NAME` showing records the user didn't make. Stop it: keep `unlock_time` short rather than 0, and find the source.
- pam_faillock counts only logins that go through PAM's `auth` stack. An SSH key login never asks for a password, so it is never counted and never locked. Notice it: `journalctl -u ssh` shows `Accepted publickey`. Expire the account (lab `users-accounts-passwords`) to shut every way in.
- Records live in `/run`, in memory, so a reboot clears every lock. An attacker who can restart the service or the machine gets fresh tries. Set `dir` to a folder on disk if locks must survive a reboot (faillock.conf(5)).
- Root is warned, not stopped, by pam_pwquality. An administrator who sets weak passwords for users undoes the policy. `enforce_for_root` closes that.

## Further consideration

1. The office's users also log in to a directory server (lab `users-reading-directory`). What would `local_users_only` in faillock.conf change, and why might you want two counters rather than one?
2. To follow the National Institute of Standards and Technology (NIST) Special Publication (SP) 800-63B instead, you would set `minlen = 15`, drop `minclass`, and refuse known-compromised passwords. cracklib's dictionary is a list of words; what would you have to add to it, and how would you keep it current?

## Where you'll see this

- `compliance-controls-failed-logins`: the same pam_faillock lines as a security control (NIST SP 800-53 AC-7), with the plan's numbers and the evidence an assessor collects.
- `compliance-reading-stigs`: a security checklist's `pam_faillock` and pwquality rules, and how each is checked.
- `users-troubleshooting`: logins that fail, read through the journal's PAM lines.

## Reference

- Robert Morris and Ken Thompson, ["Password Security: A Case History"](https://wolfram.schneider.org/bsd/7thEdManVol2/password/password.pdf), Communications of the ACM 1979 (copy from the 7th Edition Unix manual): most real passwords short strings or dictionary words (Attacks on the First Approach) (Introduction)
- [pam_pwquality(8)](https://manpages.debian.org/trixie/libpam-pwquality/pam_pwquality.8.en.html): the checks, `retry`, `enforce_for_root`, `use_authtok` and the order in front of pam_unix (Concepts, Part 1)
- [pwquality.conf(5)](https://manpages.debian.org/trixie/libpwquality-common/pwquality.conf.5.en.html): `minlen`, `minclass`, `dictcheck`, `enforcing`, `enforce_for_root`, the `pwquality.conf.d` folder and its order (Concepts, Part 2)
- [pwscore(1)](https://manpages.debian.org/trixie/libpwquality-tools/pwscore.1.en.html): reading a password from its input, the score, the exit status (Concepts, Part 2)
- [pam-auth-update(8)](https://manpages.debian.org/trixie/libpam-runtime/pam-auth-update.8.en.html): profiles in `/usr/share/pam-configs`, `--enable`, local modifications, `--force` and `.pam-old` (Concepts, Parts 1 and 3)
- [pam.conf(5)](https://manpages.debian.org/trixie/libpam-runtime/pam.conf.5.en.html): line format, `required`, `requisite`, `[success=N default=ignore]`, `die` (Concepts, Part 3)
- [pam_faillock(8)](https://man7.org/linux/man-pages/man8/pam_faillock.8.html) and its [upstream source](https://github.com/linux-pam/linux-pam/blob/master/modules/pam_faillock/pam_faillock.8.xml): `preauth`, `authfail`, the account call, root exempt by default, the example with `deny=4` and `unlock_time=1200` (Concepts, Parts 3 and 4)
- [faillock.conf(5)](https://man7.org/linux/man-pages/man5/faillock.conf.5.html) and its [upstream source](https://github.com/linux-pam/linux-pam/blob/master/modules/pam_faillock/faillock.conf.5.xml): `deny`, `fail_interval`, `unlock_time`, `even_deny_root`, `root_unlock_time`, `dir` (Concepts, Part 4, Security lens)
- [faillock(8)](https://man7.org/linux/man-pages/man8/faillock.8.html): `--user`, `--reset` (Concepts, Part 5)
- [journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html): `-t` and `--no-pager` (Part 5)
- [Arch Wiki, Security: Lock out user after three failed login attempts](https://wiki.archlinux.org/title/Security#Lock_out_user_after_three_failed_login_attempts): SSH key logins not covered by the lock (Security lens)
- [NIST SP 800-63B](https://pages.nist.gov/800-63-4/sp800-63b.html): checking new passwords against lists of compromised values (Further consideration); the limit of 100 consecutive failures (§3.2.2, Introduction, Concepts); predictable responses to composition rules and length as a primary factor (Appendix A, Strength of Passwords)
- [Linux-PAM NEWS](https://github.com/linux-pam/linux-pam/blob/master/NEWS): pam_faillock added and pam_tally, pam_tally2 deprecated in 1.4.0; pam_tally, pam_tally2 and pam_cracklib removed in 1.5.0 (Introduction)
