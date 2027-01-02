# Failed logins: AC-7 from control to evidence

## Introduction

**What it is, and the problem it solves.** A password is only as strong as the number of guesses an attacker gets. If nothing counts failed logins, a script can try common passwords against one account for as long as it likes. Control AC-7, "Unsuccessful Logon Attempts", in the National Institute of Standards and Technology (NIST) catalog Special Publication (SP) 800-53, answers that: limit the wrong passwords in a row, then act, for example by locking the account. On Linux, that limit lives in the login library Pluggable Authentication Modules (PAM), in its module `pam_faillock`.

**Where it came from.** `compliance-primer` tells why controls exist at all, and `compliance-reading-nist-controls` how the SP 800-53 catalog grew out of a federal law. The tool this lab uses has its own story. V. Samar and R. Schemers of SunSoft described PAM in October 1995, in Open Software Foundation Request for Comments 86.0. Their starting point was that authentication mechanisms "constantly evolve": flaws turn up in the algorithms, or a site wants a different security policy than its vendor's. Without a framework, each login program (they name login, rlogin, ftp and rsh among others) would have to change every time.

So the programs call one standard interface, a configuration file picks the modules, and modules can be stacked one after another ([Open Software Foundation RFC 86.0 §1](https://mirrors.edge.kernel.org/pub/linux/libs/pam/pre/doc/rfc86.0.txt.gz)).

**Where it's used today.** The same lock appears in configuration checklists and identity guidelines. The Red Hat Enterprise Linux 9 Security Technical Implementation Guide (STIG) rule RHEL-09-411075 asks for `deny = 3` in `/etc/security/faillock.conf`. NIST SP 800-63B-4 asks a verifier, the service that checks a login, to limit consecutive failed attempts too, with 100 as an upper bound ("Why count per account" has the details).

**Where this lab fits.** It opens the `compliance-controls` series, three labs that each take one control from the server's plan to a setting and saved evidence on the same nodes. `compliance-controls-audit-events` (AU-2) and `compliance-controls-boundary` (SC-7) follow.

## Before you start

- `compliance-reading-nist-controls`: control families, parameters, baselines and the three ways an assessor checks a control, in depth. The Concepts below recall what this lab uses.
- `users-accounts-passwd-shadow` (26-linux-users), if `/etc/shadow` and password hashes are new to you: where Linux keeps accounts and passwords.
- How to run a command as root and log in over Secure Shell (SSH).

## Scenario

`srv1` is a Linux server, and an assessor is about to check its security. The server has a **System Security Plan (SSP)**: the document that says how it meets each security control it must meet.

One of those controls is AC-7, "Unsuccessful Logon Attempts". It comes from the Access Control (AC) family of a catalog written by NIST: SP 800-53.

Today nothing on `srv1` counts failed logins. Anyone can guess passwords over Secure Shell (SSH) for as long as they like. Your job has three steps:

1. Meet the control with the values the plan chose.
2. Test it the way the assessor will.
3. Leave the evidence where the assessor will look for it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the server under assessment; staff accounts `alice`, `bob` and the assessor's test account `tester` | `eth1` `192.168.2.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a staff workstation, where the assessor sits | `eth1` `192.168.3.10/24` |
| `fw1` | Linux (Debian 13, systemd) | the boundary firewall; routes between the three networks (lab 3) | `eth1` `203.0.113.1/24`, `eth2` `192.168.2.1/24`, `eth3` `192.168.3.1/24` |
| `ext1` | Linux (Debian 13, systemd) | a host on the Internet | `eth1` `203.0.113.10/24` |

The lab passwords are `Lab-alice-1`, `Lab-bob-1` and `Lab-tester-1`.

> **What's real here.** Each node is a container on the lab's virtual machine, sharing its kernel. That doesn't matter for this lab: password checks happen in ordinary programs, not the kernel. `sshd`, the login library PAM and its module `pam_faillock` are the real Debian 13 packages, so the lock behaves as it would on a real Debian server.
>
> Four things differ from a real assessment:
>
> - The "attacker" and the assessor's test are a small script, `bad-logins`, that types passwords for you.
> - `sshd` has its own protection against repeated failures. It is turned off for `ws1` and `srv1` only, so you see the per-account lock on its own (explained in Concepts).
> - The plan is a short text excerpt in `/etc/ssp/parameters.txt`, not a full document.
> - You can't wait out a 30-minute lock in a lab, and you won't do the interview part of an assessment.

## Concepts for this lab

The reading `compliance-reading-nist-controls` takes AC-7 apart in depth. Here is the short version this lab needs.

### A control, its parameters and the plan

A **control** is a safeguard written so that it fits any system. It says *what* must be true, never *how*. NIST SP 800-53 Revision 5 holds about a thousand of them, in 20 families. Here is AC-7, word for word from release 5.2.0 of the catalog:

> a. Enforce a limit of [Assignment: organization-defined number] consecutive invalid logon attempts by a user during a [Assignment: organization-defined time period]; and
>
> b. Automatically [Selection (one or more): lock the account or node for an [Assignment: organization-defined time period]; lock the account or node until released by an administrator; delay next logon prompt per [Assignment: organization-defined delay algorithm]; notify system administrator; take other [Assignment: organization-defined action]] when the maximum number of unsuccessful attempts is exceeded.

The square brackets are blanks, called **organization-defined parameters**. There are two kinds:

- *Assignment* means "fill in a value", such as a number.
- *Selection* means "pick from this list".

NIST leaves them open because a bank's public website and a laboratory's lone server need different numbers. Whoever owns the system fills them in and writes the choice in the SSP. `srv1`'s plan is excerpted in `/etc/ssp/parameters.txt`:

```text
AC-7a   limit of consecutive invalid logon attempts ....... 5
AC-7a   time period in which they are counted ............. 15 minutes
AC-7b   action when exceeded .............................. lock the account for 30 minutes
```

So the control the assessor will test on `srv1` reads: *five wrong passwords in a row within 15 minutes lock that account for 30 minutes*. The fixed words come from NIST; the numbers come from the plan. The assessor checks both: that the numbers were chosen, and that the system does what they say.

### Why count per account

Guessing passwords is cheap for an attacker. Without a limit, a script tries thousands of common passwords against one account and eventually wins. AC-7 makes each account a lock that seizes after a few wrong keys.

The lock has a cost. Anyone who knows a user name can lock that user out on purpose, just by failing five times. That is why the plan chose a 30-minute lock rather than "until an administrator releases it". The help desk doesn't have to answer every lockout, and a guesser still gets only five tries every half hour.

NIST's own discussion of AC-7 pulls both ways on that choice. It warns that "due to the potential for denial of service", automatic lockouts "are usually temporary and automatically release after a predetermined, organization-defined time period". A few sentences later it says that unlocking an account automatically after a set time "is generally not permitted", although "exceptions may be required based on operational mission or need" ([SP 800-53 Rev. 5.2.0, AC-7 discussion](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json)).

The catalog doesn't say how to weigh the two. It leaves the choice to the organization, which is why srv1's plan writes its answer down and an assessor reads it there.

NIST's identity guidelines treat the same problem with a much higher ceiling. SP 800-63B-4 (July 2025) tells a verifier to limit consecutive failed attempts with one authenticator on one account to no more than 100, calls 100 "an upper bound", and lets agencies set lower limits. It chose the number to balance the chance of a correct guess against the work of recovering a locked account.

To make lockouts of real users less likely, it suggests a bot challenge before login, or waits that grow as the limit nears ([SP 800-63B-4 §3.2.2](https://pages.nist.gov/800-63-4/sp800-63b.html)). AC-7 itself sets no number. The 5 in this lab comes from the plan.

### How Linux checks a password: PAM

Programs that log people in (`sshd`, `login`, `su`, `sudo`) don't check passwords themselves. They hand the job to **PAM**, a shared library.

PAM reads a **stack** of modules from `/etc/pam.d/<service>` and runs them top to bottom, like a short checklist. Debian puts the shared part of every service's stack in `/etc/pam.d/common-auth`. The files for `sshd`, `login`, `su` and `sudo` all include it. So changing that one file changes every way into the server.

That split between the program and the check is the reason PAM exists. Ways of authenticating keep changing, and without a framework each login program would have to change every time (the Introduction has the history).

What PAM buys is the single edit above. What it costs is the same thing seen from the other side: one wrong line in a shared file affects every way in at once, as the Security lens below warns. For AC-7 the shared stack is a good fit, because the control's discussion says the limit applies "regardless of whether the logon occurs via a local or network connection" (AC-7 discussion, as above).

Each line has three parts: a type (`auth` here, for checking who you are), a **control** that says what the module's result means for the stack, and the module itself. Here is Debian's stack before you change it:

```text
auth	[success=1 default=ignore]	pam_unix.so nullok
auth	requisite			pam_deny.so
auth	required			pam_permit.so
```

Read it like a short program:

1. `pam_unix.so` checks the password against `/etc/shadow`.
2. If it succeeds, `success=1` jumps over one line, past `pam_deny.so`, to `pam_permit.so`: the login is allowed.
3. If it fails, `default=ignore` carries on to the next line. That is `pam_deny.so`, which always fails, and `requisite` stops the stack there: refused.

Two more control words appear in this lab. `required` means "must succeed, but keep running the rest". `[default=die]` means "whatever happens, stop here and fail".

### pam_faillock: counting failures

`pam_faillock.so` is the PAM module that counts failures. It keeps a small file per user under `/run/faillock/`, with one record per failed login: the time and where it came from. It runs at three points in the stack:

| Line | When it runs | What it does |
|---|---|---|
| `auth required pam_faillock.so preauth` | before the password is checked | refuses at once if the account is locked, so a correct password doesn't help a locked account |
| `auth [default=die] pam_faillock.so authfail` | only after `pam_unix` has failed | adds a record; when the count reaches `deny` within `fail_interval`, locks the account |
| `account required pam_faillock.so` | after a successful login | clears the user's records, so failures must be **consecutive** |

Its settings live in `/etc/security/faillock.conf` (`man faillock.conf`):

| Option | Meaning | Default |
|---|---|---|
| `deny` | how many failures lock the account | 3 |
| `fail_interval` | the window, in seconds, in which failures count | 900 |
| `unlock_time` | how long, in seconds, the account stays locked; 0 means until an administrator unlocks it | 600 |
| `audit` | also log locks and the user names of failed logins | not set |

The `faillock` command lists a user's records. With `--reset` it clears them: that is AC-7b's "released by an administrator".

Older hardening guides name pam_tally2, an earlier counting module. Linux-PAM no longer includes it, and says to use pam_faillock instead (the fold below has the history).

<details class="deeper"><summary>Going deeper: from pam_tally2 to pam_faillock</summary>

The module is fairly new to the main Linux-PAM project. Release 1.4.0 (June 2020) added it, in its words a "New module for locking after multiple auth failures", and stopped building the older counting modules, pam_tally and pam_tally2, by default. Release 1.5.0 (November 2020) removed them, with the note "use pam_faillock instead" ([Linux-PAM 1.4.0](https://github.com/linux-pam/linux-pam/releases/tag/v1.4.0) and [1.5.0](https://github.com/linux-pam/linux-pam/releases/tag/v1.5.0) release notes). So older hardening guides that name pam_tally2 describe a module that Linux-PAM itself no longer includes.

</details>

### The assessor's three methods

NIST SP 800-53A is the companion book that says how each control is assessed. It gives three methods:

- **Examine** documents and settings. For AC-7 it lists the access control policy, the system security plan, "system configuration settings" and "system audit records".
- **Interview** the people who run the system.
- **Test** the "mechanisms implementing access control policy for unsuccessful logon attempts": actually fail logins and watch what happens.

**Evidence** is what each method leaves behind: a copy of the setting, a note of the interview, the output of the test. This lab produces the first and the last.

### The assessor's tool, and sshd's own penalty

`bad-logins` is on `ws1` and `srv1`; read it with `cat /usr/local/bin/bad-logins`. It makes SSH password attempts without anyone typing. It works because `ssh` asks the program named in `SSH_ASKPASS` for the password when `SSH_ASKPASS_REQUIRE=force` is set (`man ssh`). You give it up to four arguments:

| Argument | Meaning | Example |
|---|---|---|
| `USER` | the account to log in as | `tester` |
| `HOST` | the server to try | `192.168.2.10` (`srv1`) |
| `COUNT` | how many attempts, one password each | `5` |
| `PASSWORD` (optional) | the password to send; leave it out to send a wrong one | `Lab-tester-1` |

It prints one line per attempt: `attempt N: refused` or `attempt N: logged in`.

OpenSSH since version 9.8 also has **PerSourcePenalties**. After failed logins it refuses the *address* that made them, for a while. That is a different safeguard, closer to AC-7b's "delay next logon prompt". It counts addresses, not accounts, so a guesser with many addresses gets around it. In this lab `ws1` and `srv1` itself are exempt (`/etc/ssh/sshd_config.d/20-assessor.conf`), so you see the per-account lock on its own. On a real server, keep the penalty for everyone.

## Part 1 — Count failures in the PAM stack

### The idea

Before changing anything, run the assessor's test and see the gap. Then put `pam_faillock` where it can see every failure.

### See it

From the **Tests** panel run **Five wrong passwords for tester from ws1**, then **Then the right password for tester**, or type them yourself. The first line sends five wrong passwords; the second sends the right one once:

```bash on:ws1
bad-logins tester 192.168.2.10 5
bad-logins tester 192.168.2.10 1 Lab-tester-1
```

```text
attempt 1: refused
attempt 2: refused
attempt 3: refused
attempt 4: refused
attempt 5: refused
attempt 1: logged in
```

Five failures, and the right password still works: no limit is enforced. On `srv1` the journal recorded every attempt, which matters for the next lab, but nothing acted on them. Look at both:

```bash on:srv1
journalctl -u ssh -n 6 --no-pager -o short-iso
faillock --user tester
```

| Part | Meaning |
|---|---|
| `journalctl` | read the systemd journal, where services write their log messages |
| `-u ssh` | only messages from the `ssh` service (the unit that runs `sshd`) |
| `-n 6` | only the last 6 lines |
| `--no-pager` | print everything and return, instead of opening a scrolling viewer |
| `-o short-iso` | print each time stamp in International Organization for Standardization (ISO) 8601 form, with the date |
| `faillock --user tester` | list `pam_faillock`'s failure records for `tester` |

The journal shows the failed passwords. `faillock` prints only its header: nothing has been counted.

The card shows what Task 1 builds. Each line from `sshd` stands for "PAM runs this module for `sshd`".

```show
title: "One login through srv1's PAM stack, with pam_faillock"
text: "Step through Task 1's test: five wrong passwords for tester, then the right one, with the module's default limit, deny = 3. Each row is one attempt, each column a line of common-auth."
simplifies: "The auth lines only; the account line and sshd's own checks are left out. The record times are the ones in Task 1's sample output of faillock --user tester."
scene:
  - type: lanes
    from: "compliance-controls-failed-logins, Task 1 (bad-logins, faillock --user tester)"
    lanes: [{a1: "1: wrong"}, {a2: "2: wrong"}, {a3: "3: wrong"}, {a4: "4: wrong"}, {a5: "5: wrong"}, {a6: "6: right"}]
    slots: [{pre: "locked? (preauth)"}, {unix: "password (pam_unix)"}, {fail: "count it (authfail)"}]
  - type: table
tables:
  "faillock --user tester":
    columns: [When, Type, Source, Valid]
    rows: []
simulate:
  - caption: "The first wrong password. preauth finds no lock and lets the stack go on; pam_unix compares it with /etc/shadow and fails; authfail writes record 1."
    mark: {a1.pre: {text: not locked, tone: ok}, a1.unix: {text: wrong, tone: bad}, a1.fail: {text: record 1, tone: warn}}
    tables: {"faillock --user tester": {set: [["2026-12-16 03:15:04", RHOST, 192.168.3.10, V]]}}
  - caption: "Two more wrong passwords, two more records. The third reaches the default deny = 3, so authfail locks tester for the default unlock_time, 600 seconds."
    mark: {a2.pre: {text: not locked, tone: ok}, a2.unix: {text: wrong, tone: bad}, a2.fail: {text: record 2, tone: warn}, a3.pre: {text: not locked, tone: ok}, a3.unix: {text: wrong, tone: bad}, a3.fail: {text: "record 3: locked", tone: bad}}
    tables: {"faillock --user tester": {set: [["2026-12-16 03:15:08", RHOST, 192.168.3.10, V], ["2026-12-16 03:15:12", RHOST, 192.168.3.10, V]]}}
  - caption: "The fourth and fifth wrong passwords: preauth sees the lock and refuses them at once. pam_unix is never asked, so no new record is written."
    mark: {a4.pre: {text: locked, tone: bad}, a4.unix: {text: not run, tone: muted}, a4.fail: {text: no record, tone: muted}, a5.pre: {text: locked, tone: bad}, a5.unix: {text: not run, tone: muted}, a5.fail: {text: no record, tone: muted}}
  - caption: "Now the right password. preauth refuses it before pam_unix is even asked, so a guesser can't learn that this guess was right."
    mark: {a6.pre: {text: "locked: refused", tone: bad}, a6.unix: {text: not asked, tone: muted}, a6.fail: {text: no record, tone: muted}}
  - caption: "The outcome: five wrong passwords left only three records, and the right password was refused too. It stays that way until the 10 minutes pass or an administrator runs faillock --reset."
```

**Predict.** The new stack puts `preauth` before `pam_unix` and `authfail` after it. On a right password, `pam_unix` must jump to `pam_permit`. How many lines must its `success=` jump skip now, and what happens if you leave it at 1?

**Task 1.** Replace `/etc/pam.d/common-auth` on `srv1` with a stack that runs `pam_faillock` before and after `pam_unix`. Then add the account line that clears the records after a good login.

Keep a root shell open on `srv1` while you edit PAM. A mistake in `common-auth` can refuse every new login, but a shell that's already open stays open. Keep a copy of the original first:

```bash on:srv1
cp /etc/pam.d/common-auth /root/common-auth.orig
cat > /etc/pam.d/common-auth <<'EOF'
# AC-7 (system security plan for srv1): count failed logins per account and lock the account.
auth	required			pam_faillock.so preauth
auth	[success=2 default=ignore]	pam_unix.so nullok
auth	[default=die]			pam_faillock.so authfail
auth	requisite			pam_deny.so
auth	required			pam_permit.so
EOF
sed -i '0,/^account/s//account\trequired\t\t\tpam_faillock.so\naccount/' /etc/pam.d/common-account
grep -v '^#' /etc/pam.d/common-account | grep .
```

| Command | What it does |
|---|---|
| `cp … /root/common-auth.orig` | saves the original stack, so you can put it back |
| `cat > /etc/pam.d/common-auth <<'EOF'` … `EOF` | replaces the file with every line up to `EOF`: the five-line stack |
| `sed -i '0,/^account/s//…/'` | edits `common-account` in place (`-i`). `0,/^account/` limits the change to the file's first line that starts with `account`; `s//…/` replaces that word with the new `account required pam_faillock.so` line, a newline (`\n`) and `account` again. The result: the new line sits just above the old first `account` line |
| `grep -v '^#' … \| grep .` | shows `common-account` without comment lines (`-v '^#'`) or empty lines (`grep .`), so you can see the new line |

Now run the two tests again from `ws1`, and read the records:

```bash on:ws1
bad-logins tester 192.168.2.10 5
bad-logins tester 192.168.2.10 1 Lab-tester-1
```

```bash on:srv1
faillock --user tester
```

```text
tester:
When                Type  Source                                           Valid
2026-12-16 03:15:04 RHOST 192.168.3.10                                         V
2026-12-16 03:15:08 RHOST 192.168.3.10                                         V
2026-12-16 03:15:12 RHOST 192.168.3.10                                         V
```

Read `faillock`'s output one column at a time:

| Column | Example | Meaning |
|---|---|---|
| `When` | `2026-12-16 03:15:04` | the time of the failed login |
| `Type` | `RHOST` | the failure came from a remote host |
| `Source` | `192.168.3.10` | that host's address: `ws1` |
| `Valid` | `V` | the record is still inside the window, so it still counts |

### What happened

The right password is refused now. Count the attempts. You sent five wrong passwords, but `faillock` lists only three records. With the module's defaults (`deny = 3`), the third failure locked `tester`. The fourth and fifth were never checked against the password at all, so they left no record. The sixth attempt, the right password, was refused for the same reason.

The success jump became `success=2` because two lines now sit between `pam_unix` and `pam_permit`: `authfail` and `pam_deny`. Had you left it at `success=1`, a right password would land on `pam_deny`, and nobody could log in. That is why you keep a shell open. On a wrong password the stack falls through to `authfail`. Its `[default=die]` both counts the failure and ends the stack as a failure.

Read what `sshd` logged for the refused right password:

```bash on:srv1
journalctl -u ssh -n 4 --no-pager -o short-iso
```

It says `Failed password for tester`, even though the password was right: `sshd` only knows that PAM said no. The `pam_faillock` line just before it, "Consecutive login failures for user tester account temporarily locked", is the part an assessor needs. Unlock `tester` before you go on:

```bash on:srv1
faillock --user tester --reset
```

```quiz
question: "tester is locked on srv1 and types the right password. Which line of common-auth refuses the login?"
choices:
  - text: "pam_faillock.so preauth, before pam_unix checks the password"
    correct: true
    why: "preauth refuses a locked account straight away, so a guesser can't even learn that a password was right."
  - text: "pam_unix.so, because the account is locked in /etc/shadow"
    why: "pam_faillock doesn't touch /etc/shadow; its lock lives in its own records, and pam_unix is never reached."
  - text: "pam_faillock.so authfail, after pam_unix succeeds"
    why: "authfail runs only when pam_unix fails; a right password jumps over it."
```

## Part 2 — Set the plan's parameters

### The idea

The control works, but with the module's defaults: three attempts and ten minutes. The plan says five attempts in 15 minutes and a 30-minute lock.

An assessor compares the two and writes a **finding**, a recorded gap, if they differ. That holds even though the server is "more secure" with three. A parameter is a decision someone made and wrote down, and the system must match it.

### How it works

`faillock.conf` takes seconds, not minutes, and each option sits on its own line. The plan's values become:

| Plan (SSP) | Option | Value |
|---|---|---|
| 5 consecutive invalid attempts | `deny` | `5` |
| within 15 minutes | `fail_interval` | `900` |
| lock for 30 minutes | `unlock_time` | `1800` |
| record it | `audit` | (no value) |

`pam_faillock` reads the file at every login, so nothing needs restarting. Options may also be written on the PAM lines (`pam_faillock.so authfail deny=5`). Keeping them in the file means one place to examine, which is where Debian's comments and the assessor both look.

```show
title: "Consecutive, within the window"
text: "Step through Task 2's test as a real run did it, with deny = 5, fail_interval = 900 and unlock_time = 1800: four wrong and the right one, then five wrong and the right one."
simplifies: "Four rounds of bad-logins from ws1, with faillock --user tester read on srv1 after each. The 30-minute lock and the 15-minute window are too long to watch in a lab: they are read from the file, not timed."
scene:
  type: lanes
  from: "compliance-controls-failed-logins, throwaway run of Task 2 (bad-logins, faillock --user tester)"
  lanes: [{r1: "4 wrong"}, {r2: "then right"}, {r3: "5 wrong"}, {r4: "then right"}]
  slots: [{said: "bad-logins said"}, {recs: "records (faillock)"}, {lock: "tester locked?"}]
simulate:
  - caption: "Four wrong passwords: attempts 1 to 4 refused, and faillock lists four records, 12:39:55 to 12:40:06. One short of deny = 5, so tester is not locked."
    mark: {r1.said: {text: refused ×4, tone: bad}, r1.recs: {text: "4 records", tone: warn}, r1.lock: {text: "no (4 < 5)", tone: ok}}
  - caption: "The right password logs in. The account line of the stack clears the records, so failures only count when they come one after another."
    mark: {r2.said: {text: logged in, tone: ok}, r2.recs: {text: "0: cleared", tone: ok}, r2.lock: {text: "no", tone: ok}}
  - caption: "Five wrong passwords in a row, 12:40:21 to 12:40:36, well inside the 900-second window: five records, and the fifth reaches deny."
    mark: {r3.said: {text: refused ×5, tone: bad}, r3.recs: {text: "5 records", tone: bad}, r3.lock: {text: "yes, 1800 s", tone: bad}}
  - caption: "Now even the right password is refused, and the five records stay. That is the plan's rule exactly: five wrong in a row within 15 minutes locks the account for 30, and four never does."
    mark: {r4.said: {text: refused, tone: bad}, r4.recs: {text: "5, unchanged", tone: bad}, r4.lock: {text: "yes", tone: bad}}
```

**Predict.** With the plan's values in place, how many wrong passwords can `tester` type and still log in with the right one next?

**Task 2.** Write the plan's values into `/etc/security/faillock.conf` on `srv1`. The `faillock --reset` at the end clears the records left from Part 1, so the test starts from zero:

```bash on:srv1
cat > /etc/security/faillock.conf <<'EOF'
# AC-7 parameters (system security plan for srv1)
# log locked-account attempts and the user names of failed logins
audit
# a: 5 consecutive invalid logon attempts within 15 minutes
deny = 5
fail_interval = 900
# b: then lock the account for 30 minutes
unlock_time = 1800
EOF
faillock --user tester --reset
```

Test the edge on both sides, from `ws1`: four wrong and then the right one, then five wrong and then the right one.

```bash on:ws1
bad-logins tester 192.168.2.10 4
bad-logins tester 192.168.2.10 1 Lab-tester-1
bad-logins tester 192.168.2.10 5
bad-logins tester 192.168.2.10 1 Lab-tester-1
```

### What happened

After four failures the right password still logged in. That success also ran the account line, which cleared the four records. So the next five started from zero, and the fifth locked the account: the last right password was refused.

Testing both sides of the limit is what turns "the file says 5" into "the system does 5". The 30-minute lock is the one value you can't watch in a short lab. The assessor examines it in the file and, on a real assessment, may come back after the period.

The window matters too. Failures older than `fail_interval` drop out, so five failures spread over an afternoon never lock anyone. That is the "consecutive … during a time period" of AC-7a.

```quiz
question: "srv1's plan says 5 attempts, but faillock.conf still has the default deny = 3. What does the assessor write?"
choices:
  - text: "A finding: the system doesn't implement the organization-defined value"
    correct: true
    why: "The control is met with the plan's parameters; a different value, even a stricter one, means the plan and the system disagree."
  - text: "Nothing, because three is stricter than five"
    why: "Assessors test against the plan. Either the plan changes, through its owner, or the setting does."
  - text: "That AC-7 doesn't apply to SSH"
    why: "AC-7 covers every logon to the system, and SSH logins go through the same PAM stack."
```

## Part 3 — Collect the evidence

### The idea

An assessor can't take your word for it, and won't be the one typing the commands on every server. **Evidence** is a record, made at a known time, of what was examined and what was tested, with the results, that someone else can read later. A good evidence file answers four questions on its own: what setting, what test, what result, and when.

```show
title: "From two methods to one evidence file"
text: "Step through what goes into AC-7.txt and who reads it. Each line means 'is copied into'."
simplifies: "Interview notes, the third method, are left out; a real assessment also records who collected the evidence."
stage:
  nodes:
    conf: {at: [40, 40], icon: "⚙", label: "faillock.conf"}
    pam: {at: [40, 220], icon: "⚙", label: "common-auth"}
    test: {at: [260, 130], icon: "🧪", label: "lock test"}
    ev: {at: [480, 130], icon: "📄", label: "AC-7.txt"}
    sar: {at: [700, 130], icon: "📋", label: "assessment report"}
  links:
    - conf-ev
    - pam-ev
    - test-ev
    - ev-sar
tables:
  "AC-7.txt":
    columns: [section, method, shows]
    rows: []
simulate:
  - caption: "The settings are copied in as they are. This is examine evidence: it shows the plan's values are configured."
    send: [{from: conf, to: ev, label: "deny = 5 …"}, {from: pam, to: ev, label: "pam_faillock lines"}]
    tables: {"AC-7.txt": {set: [["settings", "examine", "configured"]]}}
  - caption: "The test runs and its output goes in, with the time. This is test evidence: it shows the mechanism really locks the account."
    send: [{from: test, to: ev, label: "refused, records", color: "#e8590c"}]
    tables: {"AC-7.txt": {set: [["test", "test", "it works"]]}}
  - caption: "The assessor reads the file against the plan and records the outcome in the assessment report: AC-7 satisfied, or a finding if something is missing or differs."
    send: [{from: ev, to: sar, label: "evidence", color: "#2b8a3e"}]
    ports: {sar:ev: {text: "AC-7 satisfied", tone: ok}}
```

**Predict.** In Part 1, five wrong passwords left three records. The evidence test sends five wrong passwords again, now with the plan's values in place. How many records will `faillock` list this time, and why?

**Task 3.** Write `/root/evidence/AC-7.txt` on `srv1`. It holds the settings you examined, a lock test run from `srv1` itself (`127.0.0.1`), and `faillock`'s records while they're still there:

```bash on:srv1
faillock --user tester --reset
{
  echo "AC-7 evidence for srv1, collected $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo; echo "== examine: /etc/security/faillock.conf"; grep -v '^#' /etc/security/faillock.conf | grep .
  echo; echo "== examine: PAM stack (/etc/pam.d/common-auth, common-account)"
  grep -h pam_faillock /etc/pam.d/common-auth /etc/pam.d/common-account
  echo; echo "== test: five wrong passwords for tester, then the right one"
  bad-logins tester 127.0.0.1 5
  bad-logins tester 127.0.0.1 1 Lab-tester-1
  echo; echo "== test: faillock --user tester"; faillock --user tester
  echo; echo "== test: the journal"; journalctl -u ssh --since '-2min' --no-pager -o short-iso | grep -i 'faillock\|locked'
} > /root/evidence/AC-7.txt 2>&1
faillock --user tester --reset
cat /root/evidence/AC-7.txt
```

| Piece | What it does |
|---|---|
| `{ … } > /root/evidence/AC-7.txt 2>&1` | runs everything inside the braces and writes all of its output, errors too (`2>&1`), into one file |
| `date -u +%Y-%m-%dT%H:%M:%SZ` | the current time in Coordinated Universal Time (UTC), such as `2026-12-16T03:15:04Z`; `-u` means UTC, and `Z` marks it |
| `echo "== …"` | a heading, so a reader can see where each section starts |
| `grep -v '^#' … \| grep .` | the settings without comments or empty lines |
| `grep -h pam_faillock …` | the `pam_faillock` lines from both PAM files; `-h` leaves out the file names |
| `bad-logins tester 127.0.0.1 …` | the lock test, from `srv1` to itself; `127.0.0.1` is exempt from `sshd`'s penalty, like `ws1` |
| `journalctl … --since '-2min' … \| grep -i 'faillock\|locked'` | the journal lines from the last two minutes that mention the lock; `-i` ignores upper and lower case |
| the two `faillock --user tester --reset` | the first starts the test from zero; the last releases `tester` afterwards |

### What happened

The file now holds three things:

- an **examine** section: the two settings that implement the control;
- a **test** section: five refusals, then the right password refused, five `RHOST 127.0.0.1` records, and the journal's lock line;
- a time stamp in UTC, so anyone can tell when it was collected.

This time there are five records, not three: `deny` is now 5, so all five failures were counted before the lock. The `--reset` at the end releases `tester`, the way an administrator would after the test.

On a real assessment the evidence goes into the assessor's report next to the control. A missing piece, say the test without the settings, becomes a question in the interview.

```quiz
question: "Which evidence shows the control works rather than that it is configured?"
choices:
  - text: "The right password refused after five failures, with faillock's records"
    correct: true
    why: "That is the test method: the mechanism observed doing what the plan says."
  - text: "The lines of faillock.conf"
    why: "Those are examine evidence: they show the setting, not that the stack uses it."
  - text: "The SSP excerpt in /etc/ssp/parameters.txt"
    why: "That records the decision, the parameters, not the system's behavior."
```

## Summary

- A control says what must be true, the plan fills in the numbers, and the system has to do what the completed sentence says.
- You put pam_faillock in Debian's shared PAM stack before and after the password check, so every program that uses the stack counts failures per account.
- A successful login clears the records, so only failures in a row count, and only inside the time window.
- A locked account refuses even the right password, before it is checked.
- You set the plan's values and tested both sides of the limit: four failures don't lock the account, and five do.
- A stricter value than the plan's is still a finding, because the plan and the system disagree.
- Your evidence file holds what you examined, what you tested, the result and the time, so someone else can read it later.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Control | A safeguard written so that it fits any system: what must be true, never how | A control, its parameters and the plan |
| Organization-defined parameter | A blank in a control that the system's owner fills in | A control, its parameters and the plan |
| PAM | The shared library that login programs hand the password check to | How Linux checks a password: PAM |
| Stack | The list of modules PAM runs from top to bottom for one service | How Linux checks a password: PAM |
| pam_faillock | The PAM module that counts failures per account and locks it | pam_faillock: counting failures |
| Examine, interview, test | The assessor's three methods | The assessor's three methods |
| Evidence | What each method leaves behind for someone else to read | The assessor's three methods |
| Finding | A recorded gap between the plan and the system | Part 2 — Set the plan's parameters |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check compliance-controls-failed-logins
```

## Security lens

- An attacker who knows user names can lock out every account on purpose, with five wrong passwords each. Watch `journalctl -u ssh | grep 'temporarily locked'` for many accounts locking from one source.
- `pam_faillock` only sees logins that use passwords. An SSH key bypasses `pam_unix` and the count, which is why key-only SSH (`hardening-ssh-server`) and AC-7 complement each other.
- Records live in `/run/faillock`, which is cleared at every boot. Rebooting releases every lock, so an attacker with a way to reboot the server resets the count.
- An edit that breaks `common-auth` locks out everyone, administrators included. Change PAM with a root shell open, and test a new login before closing it.

## Further consideration

1. The plan chose "lock for 30 minutes" over "until released by an administrator". Which kinds of system would justify the other choice, and what does it cost the help desk?
2. Users also log in to the intranet page's application, which has its own accounts. Does AC-7 apply there, and where would its evidence come from?

## Reference

- [NIST SP 800-53 Rev. 5.2.0, AC-7 (OSCAL catalog)](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json): the control statement and its parameters, quoted in Concepts; AC-7's discussion (denial of service and temporary locks, "generally not permitted" automatic unlocking, local or network logons), quoted in Concepts
- [NIST SP 800-63B-4, Digital Identity Guidelines: Authentication and Authenticator Management (July 2025)](https://pages.nist.gov/800-63-4/sp800-63b.html), §3.2.2 Rate Limiting (Throttling): no more than 100 consecutive failed attempts, an upper bound, why that number, and the ways to reduce lockouts of real users (Introduction, Concepts); publication date from the [CSRC page](https://csrc.nist.gov/pubs/sp/800/63/b/4/final)
- V. Samar and R. Schemers (SunSoft), [Unified Login with Pluggable Authentication Modules (PAM), Open Software Foundation RFC 86.0, October 1995](https://mirrors.edge.kernel.org/pub/linux/libs/pam/pre/doc/rfc86.0.txt.gz), §1 Introduction: why PAM was designed, the login programs it names, stacking (Introduction)
- Linux-PAM release notes on GitHub, [v1.4.0 (8 June 2020)](https://github.com/linux-pam/linux-pam/releases/tag/v1.4.0) and [v1.5.0 (10 November 2020)](https://github.com/linux-pam/linux-pam/releases/tag/v1.5.0): pam_faillock added; pam_tally and pam_tally2 no longer built by default, then removed (Concepts, pam_faillock fold)
- [RHEL 9 STIG, rule RHEL-09-411075 (V-258054), Version 2 Release 10, as mirrored by stigaview](https://stigaview.com/products/rhel9/v2r10/RHEL-09-411075): check and fix text (`deny = 3` in `/etc/security/faillock.conf`); originally published by DISA as the RHEL 9 STIG (Introduction)
- [NIST SP 800-53A Rev. 5, AC-7 assessment procedure (same OSCAL catalog)](https://github.com/usnistgov/oscal-content/tree/main/nist.gov/SP800-53/rev5): the examine, interview and test objects (Concepts, Part 3)
- [faillock.conf(5)](https://manpages.debian.org/trixie/libpam-modules/faillock.conf.5.en.html): `deny`, `fail_interval`, `unlock_time`, `audit` and their defaults (Concepts, Part 2)
- [pam_faillock(8)](https://manpages.debian.org/trixie/libpam-modules/pam_faillock.8.en.html): `preauth`, `authfail` and the account phase, with the example stack (Part 1)
- [faillock(8)](https://manpages.debian.org/trixie/libpam-modules/faillock.8.en.html): listing and resetting records (Parts 1 and 3)
- [pam.conf(5)](https://manpages.debian.org/trixie/libpam-runtime/pam.conf.5.en.html): control values `required`, `requisite`, `[success=N default=ignore]`, `die` (Concepts)
- [journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html): `-u`, `-n`, `--no-pager`, `-o short-iso`, `--since` (Parts 1 and 3)
- [sshd_config(5), PerSourcePenalties and PerSourcePenaltyExemptList](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html) and the [OpenSSH 9.8 release notes](https://www.openssh.com/txt/release-9.8): the per-address penalty (Concepts)
- [ssh(1), SSH_ASKPASS and SSH_ASKPASS_REQUIRE](https://manpages.debian.org/trixie/openssh-client/ssh.1.en.html): how `bad-logins` supplies a password (Concepts)
