# PAM: how Linux decides a login

## Introduction

**What it is, and the problem it solves.** Every program that lets people in, such as `login`, `su`, `sudo` and the Secure Shell (SSH) server, must check who they are, whether they may come in now, and what to set up for them. **Pluggable Authentication Modules (PAM)** take that job out of the programs: each program hands it to one library, and the rules sit in plain files in `/etc/pam.d` that the administrator writes (pam(8)). So a new way of checking means changing a file, not every program.

**Where it came from.** Before PAM, each program that let people in did its own checking. Andrew G. Morgan, who maintained Linux-PAM, described the cost in 1997: changing the authentication scheme meant amending or rewriting every such program, login, su, passwd and the rest ([Morgan, 1997](https://www.linuxjournal.com/article/2120)).

In October 1995 Vipin Samar and Roland Schemers of SunSoft published the design as Open Software Foundation (OSF) Request for Comments (RFC) 86.0, "Unified Login with Pluggable Authentication Modules (PAM)". Its goals include letting the administrator choose the default mechanism, configuring it per application, stacking several mechanisms so that "the user should not be forced to type multiple passwords", and leaving the programs unchanged when the mechanism changes ([Samar and Schemers, OSF RFC 86.0](https://browse.dgit.debian.org/pam.git/tree/doc/specs/rfc86.0.txt), sections 1 and 3).

Linux got its own implementation quickly. Morgan's account: prompted by a comment on the linux-security mailing list, Ted Ts'o asked "Has anyone thought of implementing PAM?", Marc Ewing of Red Hat Software "quickly coded a framework for most of the library in January 1996", and Morgan maintained the code from then on. His summary of the goal is to "separate the security policy from the service offered by an application" ([Morgan, 1997](https://www.linuxjournal.com/article/2120)).

**Where this lesson fits.** This reading follows `users-reading-directory`, whose Step 4 introduced PAM's four stacks, and goes deeper into how each rule decides. The lab `users-accounts-lockout` already used two of the modules explained here, and `users-troubleshooting` follows, where failed logins are read through PAM's log lines.

## Before you start

Read `users-reading-directory` first. Its Step 4 introduced **Pluggable Authentication Modules (PAM)**: the four stacks, the four classic controls, and Debian's three-line `common-auth`. This lesson builds on that and goes deeper: how each control really decides, where the rules live, and the modules that lock, check and refuse. It also helps to have done `users-accounts-passwords`, where an expired account was refused. You should know what a password hash, a primary group and a login shell are; the labs on accounts teach them.

This is a reading, not a lab. Changing PAM is risky by nature: one wrong line can stop every login on a machine. So the commands here are shown and explained, never run, and the stacks in the step cards come from the manual pages and upstream files named on each card. Where a PYITE lab shows real output, the lesson says which lab.

## The big picture

A program that lets people in (`login`, `su`, `sudo`, the Secure Shell (SSH) server) doesn't check passwords itself. It hands the job to the PAM library through one Application Programming Interface (API). The library reads that program's file in `/etc/pam.d`, runs the modules listed there, and gives back one answer: yes or no (pam(8)).

So the administrator, not the program's author, decides how logins work. The same `sshd` can check a local password, ask a directory server, require a hardware key, or lock an account after three wrong guesses. Only the file changes.

Before PAM, each program that let people in did its own checking, so a new way of checking meant changing every one of them. PAM's design, published in 1995, set out to end that (see Introduction). The trade-off, in this lesson's own words, is the one it keeps returning to: the policy lives in plain files that one wrong line can break.

```mermaid
flowchart TD
  APP["login, su, sudo, sshd"] --> LIB["PAM library"]
  LIB --> CONF["/etc/pam.d/SERVICE"]
  CONF --> AUTH["auth stack"]
  CONF --> ACCT["account stack"]
  CONF --> PASS["password stack"]
  CONF --> SESS["session stack"]
  AUTH --> MODS["modules: pam_unix, pam_faillock, ..."]
  ACCT --> MODS
  PASS --> MODS
  SESS --> MODS
  MODS --> ANS["one answer to the program"]
```

## Concepts for this lesson

- **Service**: the name a program gives PAM, and the name of its file in `/etc/pam.d` (`login`, `sshd`, `su`).
- **Management group**: one of the four jobs, `auth`, `account`, `password` and `session`. Each has its own **stack**, an ordered list of lines.
- **Module**: a small shared library, such as `pam_unix.so`, that does one check or one task and returns a result code.
- **Control**: the second field of a line. It says how that module's result counts toward the stack's answer.
- **Return code**: what a module reports, such as `success`, `auth_err` (wrong password), `ignore` or `acct_expired`.
- **Tally**: `pam_faillock`'s per-user record of recent failed logins.
- **Lockout**: refusing every login for an account, even with the right password, for a while or until an administrator resets it.

## Four jobs, four stacks

**The plain idea.** Getting into a building with a security desk takes several separate questions. Are you who you say you are? Are you allowed in today? Do you need a new badge? And once you're in: sign the visitor book, and sign out when you leave. PAM splits a login the same way, into four **management groups**, and each one has its own list of modules (pam.conf(5)):

| Group | The question | Typical modules |
|---|---|---|
| `auth` | Is this really alice? It also grants credentials, such as group memberships | `pam_unix`, `pam_faillock`, `pam_nologin` |
| `account` | May alice use this service now? Expired, outside allowed hours, not allowed here | `pam_unix`, `pam_faillock`, `pam_nologin` |
| `password` | How is alice's password changed? | `pam_pwquality`, `pam_pwhistory`, `pam_unix` |
| `session` | What is set up before she gets her shell, and cleaned up after? | `pam_limits`, `pam_umask`, `pam_unix` |

The program calls each group at its own moment. It authenticates the user first; account management is "typically called after the user has been authenticated" (pam_acct_mgmt(3)); credentials are set before the session opens (pam_setcred(3)). The password group runs only when a password is being changed, by `passwd` or because the account stack said the password has expired.

**Why four groups and not one.** PAM's design document, Request for Comments (RFC) 86.0 of the Open Software Foundation (OSF), explains the split. Not every service needs every function: its example is that su may need only authentication, while login also has to check whether the account "has aged or expired". And a vendor can replace one area, say Kerberos authentication and password changes, while keeping the system's own account and session modules ([Samar and Schemers, OSF RFC 86.0, section 4](https://browse.dgit.debian.org/pam.git/tree/doc/specs/rfc86.0.txt)).

The analogy stops at one point. A security guard uses judgment; PAM has none. Each group's answer is pure arithmetic over the lines in its stack, which the next section explains. A module can appear in more than one group, as `pam_unix` does in all four, and does a different job in each: in `account` it checks the aging fields of `/etc/shadow` (pam_unix(8)), and in `session` it only logs the login and the logout.

```show
title: One SSH login through the four groups
text: Step through alice's password login over SSH and see which group runs when.
simplifies: One module shown per group where several run; the order of the groups is the order the PAM manuals give for a login.
scene:
  type: lanes
  from: "pam.conf(5), pam_unix(8), pam_limits(8); log lines from hardening-ssh-keys"
  lanes: [{auth: auth}, {account: account}, {password: password}, {session: session}]
  slots: [{who: "who are you?"}, {may: "may you?"}, {open: session opens}, {close: session closes}]
simulate:
  - caption: "alice types her password. The auth stack runs: pam_unix compares it with the hash in /etc/shadow, and it matches."
    pins: {now: who}
    mark: {auth.who: {text: pam_unix · success, tone: ok}}
  - caption: "The account stack runs next. pam_unix reads the aging and expiry fields in /etc/shadow: nothing has expired, so alice may log in now."
    pins: {now: may}
    mark: {account.may: {text: pam_unix · success, tone: ok}}
  - caption: "The password stack doesn't run at all. It runs only when a password is changed, by passwd or because the account stack said it must be."
    mark: {password.may: {text: not called, tone: muted}}
  - caption: "The session stack opens the session. pam_limits sets her resource limits, and pam_unix logs \"session opened for user alice\"."
    pins: {now: open}
    mark: {session.open: {text: pam_limits · pam_unix, tone: ok}}
  - caption: "alice logs out, and the session stack runs its closing half: pam_unix logs \"session closed for user alice\". The login is complete."
    pins: {now: close}
    mark: {session.close: {text: session closed, tone: info}}
```

```quiz
question: "alice's password is right, but the login fails with a message that her account has expired. Which group said no?"
choices:
  - text: "account"
    correct: true
    why: "The auth stack succeeded because the password matched. The account stack then checked the expiry date in /etc/shadow and refused."
  - text: "auth"
    why: "auth only asks whether this is really alice. A right password makes it succeed; expiry is a separate question."
  - text: "password"
    why: "The password group runs only when a password is being changed. It doesn't decide whether a login may happen."
```

## Controls: how one result counts

**The plain idea.** Each line in a stack is a check plus a rule for what its result means. Think of a hiring panel. One interviewer's "no" may sink the candidate but only after everyone has spoken, so the candidate can't tell who objected (`required`). Another interviewer can end the interview on the spot (`requisite`). A third can hire on the spot if no one has objected yet (`sufficient`). A fourth is only asked for an opinion (`optional`). The analogy stops at the vote count: PAM doesn't add up opinions, it follows exact rules per return code.

A line in a file under `/etc/pam.d` has four parts (pam.conf(5)):

```text
auth  required  pam_nologin.so  file=/etc/nologin
```

- `auth`: the management group.
- `required`: the control.
- `pam_nologin.so`: the module, a path relative to the module directory, or a full path starting with `/`.
- `file=/etc/nologin`: module arguments. Each module's own manual lists them.

A line whose group starts with `-`, such as `-session optional pam_systemd.so`, tells PAM not to log an error if the module isn't installed (pam.conf(5)).

**The simple controls.** pam.conf(5) defines each one, and also gives its exact meaning in the bracket syntax:

| Control | On success | On failure | Same as |
|---|---|---|---|
| `required` | counts as a pass, go on | the stack will fail, but the rest still runs | `[success=ok new_authtok_reqd=ok ignore=ignore default=bad]` |
| `requisite` | counts as a pass, go on | the stack fails and stops now | `[success=ok new_authtok_reqd=ok ignore=ignore default=die]` |
| `sufficient` | if nothing required failed before, the stack succeeds and stops | ignored, go on | `[success=done new_authtok_reqd=done default=ignore]` |
| `optional` | counts only if it is the only module in the stack | counts only if it is the only module in the stack | `[success=ok new_authtok_reqd=ok default=ignore]` |

Why does `required` keep going after a failure? So the user always gets the same password prompt and the same delay, and can't tell which check failed. `requisite` gives up that cover to stop early. pam.conf(5) warns that stopping early can tell an attacker which accounts exist.

That worry is older than PAM: the delay of early Unix's own login once told a guesser which user names existed.

<details class="deeper"><summary>Going deeper: the login that answered too fast</summary>

In 1979 Robert Morris and Ken Thompson described a leak in Unix's own login. It ran the slow password scramble only when the user name was valid, so a wrong name was refused at once, and a valid one about half a second later. The delay alone told a guesser which names existed. The fix was to do the scramble in both cases ([Morris and Thompson, 1979](https://wolfram.schneider.org/bsd/7thEdManVol2/password/password.pdf)).

</details>

**The bracket syntax.** `[value=action ...]` maps return codes to actions. `default` covers every code not named, and any code with no action counts as `bad` (pam.conf(5)):

| Action | What it does |
|---|---|
| `ok` | this result counts toward the stack's answer, unless something has already failed |
| `done` | like `ok`, and stop the stack now (unless an earlier failure counts) |
| `bad` | this counts as a failure; the first failure's code becomes the stack's |
| `die` | like `bad`, and stop the stack now |
| `ignore` | this result doesn't count at all |
| `N` (a number) | skip the next N lines |
| `reset` | forget everything so far and start fresh with the next line |

Debian's `common-auth`, read in `users-reading-directory`, uses a jump: `[success=1 default=ignore] pam_unix.so` skips the `pam_deny` line when the password is right.

**include and substack.** Both pull in the same group's lines from another file. With `include`, a `done` or `die` inside the pulled-in lines ends the whole stack. With `substack`, it only ends the substack, a jump can't leave it, and the parent stack counts it as one line (pam.conf(5)).

<details class="deeper"><summary>Going deeper: the same lockout written with jumps</summary>

pam_faillock(8) gives a second way to write the stack, with no `preauth` line:

```text
auth  [success=1 default=bad]  pam_unix.so
auth  [default=die]            pam_faillock.so authfail
auth  sufficient               pam_faillock.so authsucc
auth  required                 pam_deny.so
```

A right password makes `pam_unix` jump over the `authfail` line (`success=1`) to `authsucc`, which clears the tally and, being `sufficient`, ends the stack with success. A wrong password counts as `bad` and falls into `authfail`, whose `die` stops the stack. `pam_deny` is the net under both. This version doesn't tell a locked user why they are refused; the manual adds `preauth` for that.

</details>

The card follows two logins through the example auth stack from pam_faillock(8): one with the right password, one with a wrong one.

```show
title: One auth stack, a right password and a wrong one
text: Step through each line, its result, and what its control does with it.
simplifies: The manual's example without its pam_securetty and pam_env lines; no nologin file exists and alice has no recent failures.
scene:
  type: table
  from: "pam_faillock(8) example 2, pam.conf(5), pam_nologin(8), Linux-PAM"
tables:
  "auth stack":
    columns: [line, control, module, result, effect]
    rows:
      - ["1", required, pam_nologin.so, "", ""]
      - ["2", required, pam_faillock.so preauth, "", ""]
      - ["3", sufficient, pam_unix.so, "", ""]
      - ["4", "[default=die]", pam_faillock.so authfail, "", ""]
      - ["5", required, pam_deny.so, "", ""]
simulate:
  - caption: "alice types the right password. Line 1: no nologin file exists, so pam_nologin returns ignore, and required maps ignore to ignore. It doesn't count."
    tables: {"auth stack": {set: [["1", required, pam_nologin.so, ignore, not counted]]}}
    mark: {"auth stack": {"1": muted}}
  - caption: "Line 2: pam_faillock preauth finds no recent failures for alice and returns success. required counts it as a pass and goes on."
    tables: {"auth stack": {set: [["2", required, pam_faillock.so preauth, success, "ok, go on"]]}}
    mark: {"auth stack": {"2": ok}}
  - caption: "Line 3: pam_unix checks the password, and it matches. sufficient with no earlier failure means done: the stack succeeds, and lines 4 and 5 never run."
    tables: {"auth stack": {set: [["3", sufficient, pam_unix.so, success, "done: stack succeeds"]]}}
    mark: {"auth stack": {"3": ok}}
  - caption: "Now a second login, with a wrong password. Lines 1 and 2 give the same results as before. Line 3: pam_unix returns auth_err."
    tables: {"auth stack": {set: [["3", sufficient, pam_unix.so, auth_err, "ignored, go on"]]}}
    mark: {"auth stack": {"3": warn}}
  - caption: "A failed sufficient line is ignored, so line 4 runs. pam_faillock authfail adds the failure to alice's tally. [default=die] turns any result into a failure and stops."
    tables: {"auth stack": {set: [["4", "[default=die]", pam_faillock.so authfail, recorded, "die: stack fails"]]}}
    mark: {"auth stack": {"4": bad}}
  - caption: "Line 5, pam_deny, never runs. The login is refused, and alice's tally now holds one failure. It is the safety net for any path that reaches it."
    mark: {"auth stack": {"5": muted}}
```

```quiz
question: "An administrator moves `auth required pam_nologin.so` below the `sufficient pam_unix.so` line. /etc/nologin exists. What happens when alice types the right password?"
choices:
  - text: "She gets in: sufficient ends the stack before pam_nologin runs"
    correct: true
    why: "A sufficient success with no earlier failure returns at once, so a line below it never runs. pam_nologin(8) says to list it before any sufficient line for this reason."
  - text: "She is refused, because required lines always run"
    why: "required lines run only if the stack reaches them. sufficient's done stops the stack first."
  - text: "She is refused, because pam_nologin is checked before the stack starts"
    why: "PAM has no special order: lines run top to bottom, so position decides."
```

```quiz
question: "A stack's only line that fails is a `required` module. Why does PAM still run the lines after it?"
choices:
  - text: "So the user sees the same prompts either way and can't tell which check failed"
    correct: true
    why: "required records the failure but carries on; pam.conf(5) contrasts it with requisite, which returns at once and can reveal which accounts exist."
  - text: "Because a later sufficient line can still turn the failure into a success"
    why: "sufficient only ends with success if no earlier required line has failed. Once one has, the stack fails."
  - text: "Because required failures are only warnings"
    why: "The failure is final: the stack returns failure after the remaining lines have run."
```

## Where the rules live

**The plain idea.** Each program has its own rule file, named after its service: `/etc/pam.d/login`, `/etc/pam.d/sshd`, `/etc/pam.d/su`. Most of those files hold little of their own. They include shared files, so one change to a shared file changes many programs at once.

**The search order.** If `/etc/pam.d` exists, the single old file `/etc/pam.conf` is ignored. A distribution may ship its files in `/usr/lib/pam.d` instead; a file of the same name in `/etc/pam.d` overrides it (pam(8)). The file names must be lower case (pam.conf(5)).

**The fallback, `other`.** A program with no file of its own gets the rules of the service `other`. The Linux-PAM System Administrators' Guide (SAG) warns against a weak `other`, because every unknown program would get it. It suggests `pam_deny` plus `pam_warn` in all four groups, which refuses and writes a warning to the system log.

**Chains of includes.** The Arch Wiki shows how Arch Linux chains its files. A console login reads `login`, which includes `system-local-login`, which includes `system-login`, which includes `system-auth`. An SSH login goes through `sshd` and `system-remote-login` to the same `system-login` and `system-auth`. Where you put a change decides who it reaches:

```show
title: Which logins does a change reach?
text: Step through Arch Linux's include chains and see which programs a change in each file affects.
simplifies: Two of the services on a base install; each file also has lines of its own besides the include.
scene:
  type: tree
  layout: outline
  from: "Arch Wiki, PAM: PAM base-stack (pambase, util-linux, openssh)"
  nodes:
    - {id: pamd, label: /etc/pam.d}
    - {id: login, label: login, parent: pamd}
    - {id: sll, label: system-local-login, parent: login}
    - {id: sl1, label: system-login, parent: sll}
    - {id: sa1, label: system-auth, parent: sl1}
    - {id: sshd, label: sshd, parent: pamd}
    - {id: srl, label: system-remote-login, parent: sshd}
    - {id: sl2, label: system-login, parent: srl}
    - {id: sa2, label: system-auth, parent: sl2}
simulate:
  - caption: "A console login: the program login reads its own file, which pulls in system-local-login, then system-login, then system-auth."
    mark: {login: info, sll: info, sl1: info, sa1: info}
  - caption: "An SSH login: sshd's file pulls in system-remote-login, and then the same system-login and system-auth."
    mark: {login: muted, sll: muted, sl1: muted, sa1: muted, sshd: info, srl: info, sl2: info, sa2: info}
  - caption: "A new check added to system-remote-login reaches SSH logins only. Console logins never read that file."
    mark: {srl: {text: changed, tone: warn}, sl2: muted, sa2: muted, sshd: muted}
  - caption: "The same check added to system-auth reaches both, and every other service that includes it. The closer a file is to a service's own file, the fewer services it reaches."
    mark: {srl: null, sa1: {text: changed, tone: warn}, sa2: {text: changed, tone: warn}}
```

**Debian and Ubuntu: pam-auth-update.** Debian's shared files are `/etc/pam.d/common-auth`, `common-account` and the other `common-*` files, which affect all installed services. They are generated: packages that ship a PAM module drop a profile into `/usr/share/pam-configs`, and `pam-auth-update` builds the `common-*` files from the profiles you enable (pam-auth-update(8)). You run it on your own Debian or Ubuntu machine:

```text
pam-auth-update --enable PROFILE
pam-auth-update --disable PROFILE
pam-auth-update --force
```

- `--enable PROFILE` and `--disable PROFILE` turn the named profiles (from `/usr/share/pam-configs`) on or off.
- `--force` overwrites the `common-*` files even if you edited them; the edited copies are saved with a `.pam-old` suffix.
- With no options it asks, through Debian's configuration dialog, which profiles to enable.

The tool respects local edits: if you add a module inside the managed part of a `common-*` file, it treats the file as locally modified and stops changing it unless you pass `--force`. So edit by hand, or let the tool manage it, but know which one you chose.

The PYITE lab image is Debian, so its stacks are built this way. The card below reads them in a throwaway run of that image, with comment lines filtered out.

```show
title: The real stacks on a Debian 13 lab host
text: Step through the auth stack the lab image ships, then the SSH service file that pulls it in.
simplifies: "Comment and blank lines are filtered out, tabs are shown as spaces, and the sshd file is cut after five lines."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest (Debian GNU/Linux 13, trixie)"
simulate:
  - caption: "common-auth, as pam-auth-update wrote it: the three lines you read in users-reading-directory. A right password skips one line, over pam_deny."
    run:
      cmd: "grep -v '^#' /etc/pam.d/common-auth | grep -v '^$'"
      out: |
        auth    [success=1 default=ignore]    pam_unix.so nullok
        auth    requisite                     pam_deny.so
        auth    required                      pam_permit.so
      hl: {"[success=1 default=ignore]": info, "pam_deny.so": warn}
  - caption: "The SSH service's own file. Its first line includes common-auth, so a change there reaches SSH logins. pam_nologin sits in its account stack."
    run:
      cmd: "grep -v '^#' /etc/pam.d/sshd | grep -v '^$' | head -5"
      out: |
        @include common-auth
        account    required     pam_nologin.so
        @include common-account
        session [success=ok ignore=ignore module_unknown=ignore default=bad]        pam_selinux.so close
        session    required     pam_loginuid.so
      hl: {"@include common-auth": ok, "pam_nologin.so": info}
  - caption: "The faillock tool ships with the image, but no stack line calls pam_faillock, so a new account's tally is empty: a header and no failures."
    run:
      cmd: "useradd -m alice; faillock --user alice"
      out: |
        alice:
        When                Type  Source                                           Valid
      hl: {"alice:": info}
  - caption: "In the end: the common-* files hold the shared stacks, each service includes them, and lockout starts only once pam_faillock lines are added, as the sections below show."
    run:
      hl: {"Valid": ok}
```

**Red Hat Enterprise Linux (RHEL): authselect.** RHEL and Fedora use `authselect`. Instead of letting you build stacks, it ships tested **profiles**, such as `local`, `sssd` and `winbind`, and optional **features** you switch on (authselect(8) and the project's README). It writes `system-auth`, `password-auth` and a few others, "included from nearly all individual service configuration files", and makes the system files symbolic links to its own copies to show that it owns them.

```text
authselect current
authselect select local with-faillock
authselect enable-feature with-pwhistory
authselect check
```

- `current` prints the selected profile and its features.
- `select local with-faillock` activates the `local` profile (local accounts only) with the `with-faillock` feature. Add `--force` the first time, to replace files authselect didn't write; it backs them up first.
- `enable-feature with-pwhistory` adds one feature to the profile already selected.
- `check` reports whether the files are still the ones authselect wrote, or were edited by hand.

authselect leaves a configuration it didn't create alone, and refuses to overwrite a hand-edited one unless you pass `--force`. authselect generates its files from scratch, so a hand edit is gone the next time they are written with `--force`. To change PAM beyond the features, the manual's way is a custom profile (`authselect create-profile`), not an edit.

```quiz
question: "On a RHEL server, a colleague added a line to /etc/pam.d/system-auth by hand. A week later the line is gone. What is the most likely reason?"
choices:
  - text: "Someone ran an authselect command, which rewrote the files from the profile"
    correct: true
    why: "authselect generates system-auth from its profile; a hand edit isn't in the profile, so the next write drops it. A custom profile keeps such a change."
  - text: "PAM removes lines that fail"
    why: "PAM never edits its files. A bad line makes logins fail and is logged, but stays."
  - text: "pam-auth-update regenerated the common files"
    why: "pam-auth-update is Debian's tool for the common-* files; RHEL's shared files come from authselect."
```

## New passwords: quality and history

**The plain idea.** When someone changes a password, the password stack gets two chances to say "not that one": too weak, or used before. Only after those checks does `pam_unix` write the new hash to `/etc/shadow`.

**pam_pwquality** asks for the new password, checks it, then asks again to confirm it. Its checks include: a palindrome, only a change of case from the old one, too similar to the old one, too short, a rotated old password, the user's name inside it, and a dictionary word (pam_pwquality(8)). Its settings live in `/etc/security/pwquality.conf` and files in `/etc/security/pwquality.conf.d`, and arguments on the module line override them (pwquality.conf(5)):

| Setting | What it does | Default |
|---|---|---|
| `minlen` | the minimum "size", where each character class can earn extra credit (below) | 8, never below 6 |
| `dcredit`, `ucredit`, `lcredit`, `ocredit` | positive: the most credit digits, upper case, lower case or other characters can earn; negative: the minimum number required | 0 |
| `minclass` | how many of the four classes must appear | 0 (off) |
| `difok` | how many characters must change from the old password | 1 |
| `dictcheck`, `usercheck` | reject dictionary words, and passwords containing the user name | 1 (on) |
| `retry` | how many tries before the command gives up | 1 |
| `enforce_for_root` | apply the checks to root too | off |

Credits are the confusing part. With a positive credit, each such character counts as one extra character of length, up to the credit. In the manual's example `minlen=15 dcredit=2 ocredit=2`, up to two digits and up to two symbols each count once more, so a password with both can be up to four characters shorter than 15.

With negative credits, `dcredit=-1 ucredit=-1 ocredit=-1` means at least one digit, one upper-case letter and one symbol, with no extra credit. Root is warned but not stopped unless `enforce_for_root` is set.

**pam_pwhistory** keeps the last passwords of each user, by default 10 (`remember`), in `/etc/security/opasswd`, and refuses a new password that is on that list (pam_pwhistory(8)). It stores them on the local machine, so its manual notes it makes little sense for directory accounts such as those in Lightweight Directory Access Protocol (LDAP).

The order matters. Each later line takes the password the first one asked for, through `use_authtok`, instead of asking again. The card follows the password stack of authselect's `local` profile with `with-pwhistory` on.

```show
title: Three tries at a new password
text: Step through alice's passwd runs and see which line stops each bad password.
simplifies: The profile's pam_localuser line (which skips the history check for non-local users) and the systemd-homed line are left out.
scene:
  type: table
  from: "authselect profiles/local/system-auth (upstream), pam_pwquality(8), pam_pwhistory(8)"
tables:
  "password stack":
    columns: [line, control, module, result, effect]
    rows:
      - ["1", requisite, pam_pwquality.so, "", ""]
      - ["2", requisite, pam_pwhistory.so use_authtok, "", ""]
      - ["3", sufficient, pam_unix.so ... use_authtok, "", ""]
      - ["4", required, pam_deny.so, "", ""]
simulate:
  - caption: "alice runs passwd and types a new password that is too short. pam_pwquality rejects it, and requisite stops the stack at once. Nothing changes."
    tables: {"password stack": {set: [["1", requisite, pam_pwquality.so, too short, "die: stack fails"]]}}
    mark: {"password stack": {"1": bad}}
  - caption: "Second run: a long, mixed password, but one she used last year. pam_pwquality accepts it and hands it on."
    tables: {"password stack": {set: [["1", requisite, pam_pwquality.so, success, "ok, go on"]]}}
    mark: {"password stack": {"1": ok}}
  - caption: "pam_pwhistory finds it among the remembered passwords in /etc/security/opasswd and refuses. requisite stops the stack again."
    tables: {"password stack": {set: [["2", requisite, pam_pwhistory.so use_authtok, in history, "die: stack fails"]]}}
    mark: {"password stack": {"2": bad}}
  - caption: "Third run: a new password she has never used. pam_pwquality and pam_pwhistory both pass it."
    tables: {"password stack": {set: [["2", requisite, pam_pwhistory.so use_authtok, success, "ok, go on"]]}}
    mark: {"password stack": {"2": ok}}
  - caption: "pam_unix writes the new hash to /etc/shadow, and sufficient ends the stack with success. pam_deny never runs. The password is changed."
    tables: {"password stack": {set: [["3", sufficient, pam_unix.so ... use_authtok, success, "done: stack succeeds"]]}}
    mark: {"password stack": {"3": ok, "4": muted}}
```

```quiz
question: "pwquality.conf sets minlen=12 and enforcing is on, yet root sets a 6-character password for alice and it works. Why?"
choices:
  - text: "The checks only warn root unless enforce_for_root is set"
    correct: true
    why: "pwquality.conf(5): by default root gets the message but may change the password anyway."
  - text: "minlen can't be set above 8"
    why: "8 is the default; the lowest allowed value is 6, and there is no such upper limit."
  - text: "pam_pwhistory overrides pam_pwquality"
    why: "pam_pwhistory only compares against old passwords; it doesn't relax quality checks."
```

## Locking out guessers: pam_faillock

**The plain idea.** A bank card is retained after three wrong personal identification numbers (PINs). `pam_faillock` does the same for logins: it counts recent failures per user and, past a limit, refuses even the right password for a while. Where the analogy stops: the lock ends by itself after a set time, and by default it never locks root.

pam_faillock is the current module for this job. A guide that edits pam_tally2 lines describes an older module that current Linux-PAM no longer ships ([Linux-PAM NEWS](https://github.com/linux-pam/linux-pam/blob/master/NEWS)); lab `users-accounts-lockout` tells when the old modules were replaced.

**The settings** live in `/etc/security/faillock.conf`, which both manuals prefer to module arguments (faillock.conf(5)):

| Setting | Meaning | Default |
|---|---|---|
| `deny` | how many consecutive failures lock the account | 3 |
| `fail_interval` | the window, in seconds, the failures must fall into | 900 (15 minutes) |
| `unlock_time` | seconds until the lock lifts by itself; 0 means only an administrator can lift it | 600 (10 minutes) |
| `even_deny_root` | lock root too | off |
| `silent` | don't tell the user the account is locked | off |
| `dir` | where the tallies are kept | `/run/faillock` |

**Three calls in the stack.** The module runs at up to three points (pam_faillock(8)):

- `preauth`, before the password, refuses at once if the account is locked.
- `authfail`, after a failed password, records the failure.
- `authsucc`, or the module in the `account` stack, clears the tally after a success, which is what makes "consecutive" mean consecutive.

The `account` call clears it only if the `auth` stack ran first, so a job like `cron` that only runs `account` can't wipe someone's failures.

```show
title: alice's tally fills up to the deny limit
text: Step through three wrong passwords, a lockout that refuses the right one, and an administrator's reset, with faillock.conf's defaults.
simplifies: All attempts fall inside the 15-minute window; the delay after each failure is not shown.
scene:
  type: table
  from: "faillock.conf(5) defaults, pam_faillock(8) examples, faillock(8), Arch Wiki Security"
tables:
  "alice in /run/faillock":
    columns: [attempt, password, tally, result]
    rows: []
simulate:
  - caption: "alice mistypes her password. authfail records the failure: her tally is 1 of deny=3."
    tables: {"alice in /run/faillock": {set: [["1", wrong, "1", refused]]}}
    mark: {"alice in /run/faillock": {"1": warn}}
  - caption: "A second wrong password, still inside fail_interval (900 seconds). The tally is 2."
    tables: {"alice in /run/faillock": {set: [["2", wrong, "2", refused]]}}
    mark: {"alice in /run/faillock": {"2": warn}}
  - caption: "A third wrong password. The tally reaches deny, 3, and the account is now locked."
    tables: {"alice in /run/faillock": {set: [["3", wrong, "3", "refused, now locked"]]}}
    mark: {"alice in /run/faillock": {"3": bad}}
  - caption: "alice remembers the right password. preauth sees the lock and refuses anyway. Without silent, she is told her account is locked."
    tables: {"alice in /run/faillock": {set: [["4", right, "3", refused (locked)]]}}
    mark: {"alice in /run/faillock": {"4": bad}}
  - caption: "She calls the help desk. An administrator runs faillock --user alice --reset and her records are cleared. Waiting out unlock_time, 600 seconds, would also have worked."
    tables: {"alice in /run/faillock": {set: [[reset, "", "0", records cleared]]}}
    mark: {"alice in /run/faillock": {reset: info}}
  - caption: "She tries again with the right password and gets in. The lock is over and her tally is clear."
    tables: {"alice in /run/faillock": {set: [["5", right, "0", logged in]]}}
    mark: {"alice in /run/faillock": {"5": ok}}
```

**Viewing and resetting.** The `faillock` command reads and clears the tallies (faillock(8)). Run it as root on your own Debian or RHEL machine; `compliance-reading-stigs` shows how a security checklist states the `deny` rule.

```text
faillock --user alice
faillock --user alice --reset
```

- `--user alice` names the account. Alone, the command displays alice's recent failed attempts.
- `--reset` clears her records instead of displaying them, which lifts the lock.
- `--dir PATH` reads another tally folder, if `dir` was changed in `faillock.conf`.

The tally folder `/run/faillock` is usually in memory, so a reboot also clears every lock. To keep locks over a reboot, point `dir` at a folder on disk (faillock.conf(5)).

**Two side effects to know.**

- Anyone who knows a user name can lock that user out on purpose, just by guessing badly. That is why the manual warns against permanent locks (`unlock_time=0`) and why root is spared by default.
- The Arch Wiki notes the lock covers password logins only: SSH public key logins are still accepted. In `hardening-ssh-keys`, the journal (the system log that systemd keeps) shows `Accepted publickey` from the SSH server itself, then `pam_unix` session lines.

<details class="deeper"><summary>Going deeper: "after deny failures" or "more than deny"?</summary>

The manuals word the limit two ways. faillock.conf(5) says access is denied if the failures "exceed" `deny`. But pam_faillock(8)'s own example says `deny=4` locks "after 4 consecutive failed logins", and the Arch Wiki describes its default as a lock "after 3 failed login attempts". The card follows the example and the wiki: with `deny=3`, the third failure locks and the fourth attempt is refused. Test it on your own system before you rely on the exact count.

The module also leaks one fact by default. Failures aren't recorded for user names that don't exist, so an account that never locks is an account that doesn't exist. `silent` (and not using `requisite` on `preauth`) hides that difference (the notes in pam_faillock(8)).

</details>

```quiz
question: "deny=3 and unlock_time=600. bob types two wrong passwords, then the right one, then two wrong ones again. The stack calls pam_faillock in the account stack. Is he locked?"
choices:
  - text: "No: the successful login cleared his tally, so he has only two consecutive failures"
    correct: true
    why: "The account-stack call (or authsucc) clears the record after a full successful login, so only consecutive failures count."
  - text: "Yes: four failures inside fail_interval exceed deny"
    why: "That happens only when nothing clears the tally on success; pam_faillock(8) says the lock is then done on non-consecutive failures too."
  - text: "Yes, for 600 seconds after the right password"
    why: "A right password while not locked is a normal login; it doesn't start a lock."
```

## Closing the door on purpose

**The plain idea.** Sometimes you want nobody to log in: during maintenance, or for an account that runs a service and should never have a person behind it. Linux has three different tools for this, at three different levels.

**pam_nologin, for everyone at once.** While a file `/run/nologin` or `/etc/nologin` exists, `pam_nologin` refuses every user except root and shows them the file's contents (pam_nologin(8)). It works only for the services whose stacks include it, so the manual says to put it in every login method's stack. It must sit as `required` above any `sufficient` line, as the quiz above showed. Because it's `required`, the user still types a password before being refused.

One argument breaks this. `successok` makes `pam_nologin` return success when no file exists, instead of ignore. pam_nologin(8) warns that a failing `sufficient` line could then lead to a successful login, because the nologin check succeeded. Leave it off.

**The nologin shell, for one account.** An account whose shell field is `nologin` can authenticate, but its "shell" just prints a message and exits with status 1 (nologin(8)). In `users-accounts-passwd-shadow` you saw it print `This account is currently not available.` for a system account. The message can come from `/etc/nologin.txt`. Note the two similar names: `/etc/nologin` stops everyone through PAM, while `/etc/nologin.txt` only changes the text of the nologin shell.

**A restricted shell, to narrow a login.** If bash starts as `rbash`, or with `-r`, it is restricted. It refuses `cd`, changing `PATH` or `SHELL`, running a command whose name contains `/`, redirecting output with `>`, and `exec` (bash(1), the restricted shell section). The user can run only what `PATH` finds. But the manual adds that a shell script started from rbash runs without the restrictions, so the commands you put on that `PATH` decide how much the restriction is worth.

```quiz
question: "During maintenance you create /etc/nologin. alice still gets in through a program whose PAM file lacks pam_nologin. What does that tell you?"
choices:
  - text: "pam_nologin only protects the services whose stacks include it"
    correct: true
    why: "The file does nothing on its own; each service's PAM stack must call pam_nologin, which is why the manual says to secure every login method with it."
  - text: "alice must be root"
    why: "Possible, but the question says the program's file lacks pam_nologin, which is enough to explain it."
  - text: "The file must be called /etc/nologin.txt"
    why: "That file only changes the nologin shell's message; pam_nologin reads /run/nologin or /etc/nologin."
```

## The session stack: limits and umask

**The plain idea.** Once a login is allowed, the session stack prepares the user's working space before the shell starts. Two of its modules shape what every process in the login may do.

**pam_limits** sets resource limits from `/etc/security/limits.conf` and the files in `/etc/security/limits.d`, read in name order; it applies to root too (pam_limits(8)). You set and measured these limits in `users-permissions-limits`.

**pam_umask** sets the file creation mask, the umask, that decides the permissions of new files. It takes the first value it finds: a `umask=` entry in the user's comment field of `/etc/passwd`, the module's `umask=` argument, `UMASK` in `/etc/login.defs`, then `/etc/default/login`. With `usergroups`, a user whose primary group has their own name gets group bits equal to the owner bits, so `022` becomes `002` (pam_umask(8)). `users-permissions-umask-special` shows what a umask does to new files.

Both act only where a PAM session opens. A service started by systemd opens no PAM session unless its unit asks for one, which is why `users-permissions-limits` found such services taking limits from systemd instead.

## What goes wrong and how you'd see it

**The plain idea.** PAM errs on the side of saying no. The SAG puts it plainly: configuration errors "can disable access to your system partially, or completely". A broken line usually locks people out rather than letting everyone in, but not always: the Arch Wiki warns a bad change can also let every user in.

| What happened | What you'd see |
|---|---|
| A wrong password | a `pam_unix(<service>:auth): authentication failure` line in the journal, naming the user |
| A line PAM can't read | logins fail; pam.conf(5) says the error is written to the system log |
| A module that isn't installed | an error in the log, unless the group starts with `-` |
| A program with no file of its own | it falls back to `other`; with `pam_warn` there, a warning in the log |
| An account locked by faillock | the right password is refused; without `silent`, the user is told; `faillock --user` shows the tally |
| A deleted `/etc/pam.d` | the SAG: "This will lock you out of your own system!" |

The log lines name the module, the service and the group. In `users-troubleshooting`, a wrong password left this line in the journal:

```text
srv1 su[222]: pam_unix(su-l:auth): authentication failure; logname= uid=65534 euid=0 tty=/dev/pts/1 ruser=nobody rhost=  user=dave
```

Read it as: module `pam_unix`, service `su-l` (the file `/etc/pam.d/su-l`), group `auth`, then who asked (`ruser=nobody`) and for whom (`user=dave`).

**The safe way to change PAM.** A change doesn't affect sessions that are already logged in (Arch Wiki). That gives you a safety rope:

```mermaid
flowchart TD
  A["Open a root shell and keep it open"] --> B["Back up the file, or use the distribution's tool"]
  B --> C["Make one change"]
  C --> D["Log in again in a second session"]
  D --> E{"Login works as intended?"}
  E -->|yes| F["Test a wrong password too, then close the spare shell"]
  E -->|no| G["Undo the change from the open root shell"]
  G --> C
```

1. **Keep a root shell open** the whole time. It was authenticated before your change, so it keeps working even if the new stack refuses everyone.
2. **Back up first**, or let the tool do it: `authselect select --force` saves a backup, and `pam-auth-update --force` saves `.pam-old` copies.
3. **Test from a second session** as an ordinary user: the right password, a wrong one, and `sudo`. The Arch Wiki suggests checking "from another user on another console". authselect's `local` profile warns, for one risky feature: make sure you can log in "before losing root privileges".
4. **Change one thing at a time**, so a failure points at one line.

If you are already locked out, the SAG's advice is to restore from a backup or boot a rescue system and fix the file from there.

```quiz
question: "You edit /etc/pam.d/common-auth over SSH, log out to test, and now nobody can log in. What should you have done differently?"
choices:
  - text: "Kept the original root session open and tested from a second session"
    correct: true
    why: "PAM changes don't affect sessions already logged in, so the open shell could have undone the edit."
  - text: "Restarted sshd after the edit"
    why: "A restart doesn't repair a broken line in the stack; only undoing the edit does."
  - text: "Run pam-auth-update before logging out"
    why: "It would regenerate the file from profiles, possibly fixing it, but only if you are still logged in to run it. The open session is what matters."
```

## Summary

- A program hands its login decision to PAM. The rules live in files under /etc/pam.d, so the administrator can change them without touching the program.
- PAM splits a login into four management groups: auth, account, password and session. Each has a stack of its own.
- The control says how a module's result counts. Required fails at the end, requisite fails at once, sufficient can end the stack with success, and optional counts only when it is the stack's only module.
- The bracket syntax says the same thing return code by return code, and can jump over lines. Order matters, because lines run from top to bottom.
- Debian generates its shared files with pam-auth-update, and Red Hat Enterprise Linux with authselect. Know which tool owns a file before you edit it.
- pam_pwquality and pam_pwhistory judge a new password before pam_unix writes its hash.
- pam_faillock counts failed logins in a row, locks the account for a while, and spares root by default. SSH key logins aren't covered.
- Before you change PAM, keep a root shell open, back up, test from a second session, and change one thing at a time.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service | The name a program gives PAM, and the name of its file in /etc/pam.d | Concepts for this lesson |
| Management group | One of PAM's four jobs: auth, account, password or session | Four jobs, four stacks |
| Stack | The ordered list of lines for one management group | Concepts for this lesson |
| Module | A small shared library that does one check or task and returns a code | Concepts for this lesson |
| Control | The field that says how a module's result counts | Controls: how one result counts |
| Return code | What a module reports, such as success or a wrong password | Concepts for this lesson |
| Substack | Lines pulled in from another file that the parent stack counts as one line | Controls: how one result counts |
| Fallback service (other) | The rules for a program with no file of its own | Where the rules live |
| Profile | A tested set of PAM lines that a distribution's tool turns on or off | Where the rules live |
| Credit | Extra length that a kind of character earns, or a minimum number of them | New passwords: quality and history |
| Tally | The record of a user's recent failed logins | Locking out guessers: pam_faillock |
| Lockout | Refusing every login for an account for a while, even with the right password | Locking out guessers: pam_faillock |

## Check your understanding

1. A stack has `required A`, `sufficient B`, `required C`. A fails and B succeeds. Does the stack succeed?

   <details class="deeper"><summary>Answer</summary>

   No. sufficient returns success only if no earlier required line has failed. A failed, so B's success doesn't end the stack, C runs, and the stack returns A's failure.

   </details>

2. You want a new check for SSH logins only on an Arch Linux machine. Which file do you change, and why not `system-auth`?

   <details class="deeper"><summary>Answer</summary>

   `system-remote-login` (or `sshd` itself). `system-auth` is included by console logins too, so a change there reaches every login that includes it.

   </details>

3. A RHEL server's `authselect check` says the configuration was edited without authselect. What does that mean for your next `authselect` command?

   <details class="deeper"><summary>Answer</summary>

   authselect won't overwrite the hand-edited files unless you pass `--force`, and with `--force` the hand edits are replaced by the profile (after a backup). Put lasting changes in a custom profile.

   </details>

4. Users report being locked out after a few typos, and the server's tallies survive reboots. Which settings in `faillock.conf` would you look at first?

   <details class="deeper"><summary>Answer</summary>

   `deny` (how many failures lock), `unlock_time` (0 means only `faillock --reset` unlocks) and `dir` (a folder on disk instead of `/run/faillock` keeps tallies over a reboot).

   </details>

5. Why does `pam_limits` not apply to a web server that systemd starts?

   <details class="deeper"><summary>Answer</summary>

   `pam_limits` runs in the session stack, and a systemd service opens no PAM session unless its unit asks for one. Its limits come from systemd.

   </details>

## Where you'll see this

- `users-reading-directory`: PAM's four stacks first met, with `pam_sss` asking a directory server.
- `users-accounts-passwd-shadow`: the `nologin` shell refusing a system account.
- `users-accounts-passwords`: the account stack refusing an expired account with the right password.
- `users-permissions-limits`: `pam_limits` in the session stack, and services that skip it.
- `users-permissions-umask-special`: the umask that `pam_umask` sets at login.
- `users-troubleshooting`: logins that fail, read through the journal's `pam_unix` lines.
- `hardening-ssh-keys`: a key login that leaves only session lines from PAM.
- `hardening-ssh-server`: `UsePAM` and the keyboard-interactive questions that come from PAM.
- `compliance-reading-stigs`: a security checklist's `pam_faillock` rule and how it is checked.

## Reference

- [pam(8)](https://man7.org/linux/man-pages/man8/pam.8.html): the four management groups, `/etc/pam.d` replacing `/etc/pam.conf`, vendor files in `/usr/lib/pam.d`, errors to syslog (The big picture, Four jobs, Where the rules live)
- V. Samar and R. Schemers (SunSoft), ["Unified Login with Pluggable Authentication Modules (PAM)"](https://browse.dgit.debian.org/pam.git/tree/doc/specs/rfc86.0.txt), Open Software Foundation RFC 86.0, October 1995 (copy in Debian's PAM sources): the problem, the design goals (section 3) and why the four functions are separate (section 4) (Introduction, Four jobs)
- Robert Morris and Ken Thompson, ["Password Security: A Case History"](https://wolfram.schneider.org/bsd/7thEdManVol2/password/password.pdf), Communications of the ACM 22(11), November 1979, [doi:10.1145/359168.359172](https://doi.org/10.1145/359168.359172) (read in the copy from the 7th Edition Unix manual): the login delay that revealed valid user names (section "A Subtle Point") (Controls, Going deeper: the login that answered too fast)
- Andrew G. Morgan, ["Pluggable Authentication Modules for Linux"](https://www.linuxjournal.com/article/2120), Linux Journal, 1 December 1997: rewriting every program before PAM, Ted Ts'o's question, Marc Ewing's framework of January 1996, separating policy from service (Introduction)
- [Linux-PAM NEWS](https://github.com/linux-pam/linux-pam/blob/master/NEWS): pam_faillock added and pam_tally, pam_tally2 deprecated in 1.4.0; those and pam_cracklib removed in 1.5.0 (Locking out guessers)
- [pam.conf(5)](https://man7.org/linux/man-pages/man5/pam.conf.5.html): the line format, the groups, the `-` prefix, the simple controls and their bracket equivalents, actions, `include` and `substack`, `other`, malformed lines logged (Four jobs, Controls, Where the rules live, What goes wrong)
- [pam_acct_mgmt(3)](https://man7.org/linux/man-pages/man3/pam_acct_mgmt.3.html) and [pam_setcred(3)](https://man7.org/linux/man-pages/man3/pam_setcred.3.html): when account management and credentials run in a login (Four jobs)
- [pam_unix(8)](https://man7.org/linux/man-pages/man8/pam_unix.8.html): password check, shadow aging in `account`, session logging (Four jobs)
- [pam_faillock(8)](https://man7.org/linux/man-pages/man8/pam_faillock.8.html): `preauth`, `authfail`, `authsucc`, the account call, the two example stacks, the user-existence leak, `/run/faillock` (Controls, Locking out guessers)
- [faillock.conf(5)](https://man7.org/linux/man-pages/man5/faillock.conf.5.html): `deny`, `fail_interval`, `unlock_time`, `even_deny_root`, `silent`, `dir` and their defaults (Locking out guessers)
- [faillock(8)](https://man7.org/linux/man-pages/man8/faillock.8.html): `--user`, `--reset`, `--dir` (Locking out guessers)
- [pam_pwquality(8)](https://manpages.debian.org/trixie/libpam-pwquality/pam_pwquality.8.en.html) and [pwquality.conf(5)](https://manpages.debian.org/trixie/libpwquality-common/pwquality.conf.5.en.html): the checks, credits, `minlen`, `difok`, `enforce_for_root`, the examples (New passwords)
- [pam_pwhistory(8)](https://man7.org/linux/man-pages/man8/pam_pwhistory.8.html): `remember`, `/etc/security/opasswd`, `use_authtok`, local storage only (New passwords)
- [pam_nologin(8)](https://man7.org/linux/man-pages/man8/pam_nologin.8.html): `/run/nologin`, `/etc/nologin`, root exempt, `required` before `sufficient` (Controls, Closing the door)
- [nologin(8)](https://man7.org/linux/man-pages/man8/nologin.8.html): the refusing shell, exit status 1, `/etc/nologin.txt` (Closing the door)
- [bash(1), restricted shell](https://man7.org/linux/man-pages/man1/bash.1.html): what `rbash` refuses, scripts run unrestricted (Closing the door)
- [pam_limits(8)](https://man7.org/linux/man-pages/man8/pam_limits.8.html) and [pam_umask(8)](https://man7.org/linux/man-pages/man8/pam_umask.8.html): session-only modules, file order, umask sources, `usergroups` (The session stack)
- [pam-auth-update(8)](https://manpages.debian.org/trixie/libpam-runtime/pam-auth-update.8.en.html): profiles in `/usr/share/pam-configs`, `common-*`, local edits, `--enable`, `--disable`, `--force`, `.pam-old` (Where the rules live, What goes wrong)
- [authselect(8)](https://github.com/authselect/authselect/blob/master/src/man/authselect.8.adoc), [the authselect README](https://github.com/authselect/authselect) and [the `local` profile](https://github.com/authselect/authselect/tree/master/profiles/local): profiles, features, `select`, `enable-feature`, `current`, `check`, `--force` and backups, generated files, the password stack template (Where the rules live, New passwords, What goes wrong)
- [The Linux-PAM System Administrators' Guide, Security issues](https://www.chiark.greenend.org.uk/doc/libpam-doc/html/sag-security-issues-wrong.html) and [a weak `other`](https://www.chiark.greenend.org.uk/doc/libpam-doc/html/sag-security-issues-other.html): lockouts from configuration errors, recovery, the `pam_deny` plus `pam_warn` example (Where the rules live, What goes wrong)
- [Arch Wiki, PAM](https://wiki.archlinux.org/title/PAM): include chains, changes not affecting logged-in sessions, test from another console (Where the rules live, What goes wrong)
- [Arch Wiki, Security: Lock out user after three failed login attempts](https://wiki.archlinux.org/title/Security#Lock_out_user_after_three_failed_login_attempts): defaults, SSH keys not covered, persistent locks (Locking out guessers)
