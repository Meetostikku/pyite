# Hardening troubleshooting

## Introduction

**What this lab is about.** Every layer this module adds to a server works by saying no. The primer `hardening-primer` set out the layers: close the doors nobody uses, give each account only what its job needs, and add rules that even root can't override. A refusal is such a layer doing its job. When it refuses someone who should get in, the work is to find out why from the evidence, and to fix the cause without weakening the layer.

**Where it came from.** The rules for Secure Shell (SSH) logins, including what a refused client is told, are set out in Request for Comments (RFC) 4252, The Secure Shell Authentication Protocol. It was written by Tatu Ylonen and edited by Chris Lonvick ([RFC 4252](https://www.rfc-editor.org/rfc/rfc4252.html)).

**Where this lab fits.** This is the module's troubleshooting lab, and its last. It uses what `hardening-ssh-keys`, `hardening-ssh-server` and `hardening-mac` built, with faults for you to find yourself.

## Before you start

- `hardening-ssh-keys`, `hardening-ssh-server`: keys, `authorized_keys`, `known_hosts`, `sshd_config`, `sshd -T`.
- `users-accounts-groups`, `users-permissions-modes`: groups, owners and the mode bits.
- `hardening-mac`: AppArmor profiles, complain and enforce mode, reading a denial.
- **systemd services**: reading a unit's state and its log lines in the journal.

## Scenario

The office tightened its servers last month. On `srv1` it now has:

- SSH logins with keys only, and no root logins;
- a group that decides who may log in;
- a mandatory access control profile around a job that runs as root.

Security that works also says no, and this week four people say it says no to them. Each ticket is one small fault.

Fix each one **without weakening the policy**: no passwords back on, no checks turned off, no profile in complain mode.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office file server | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | the office workstation; alice, bob and carol log in to `srv1` from here | `eth1` `192.168.1.20/24` |

| Ticket | From | What they wrote |
|---|---|---|
| 1 | carol | "My key stopped working on `srv1` this week. I didn't touch my key." |
| 2 | bob | "I'm an admin now, my key is on `srv1`, and it still says *Permission denied*." |
| 3 | alice | "My nightly copy to `srv1` has failed every night since `srv1` was rebuilt." |
| 4 | the office manager | "The inbox index on `srv1` stopped updating. The job runs as root and still gets *Permission denied*." |

The **Tests** panel has one button per ticket that runs the user's own command. You are `root` on both nodes; become a user with `su - carol` and the like, and `exit` to return.

**What's real here.** `ssh`, `sshd`, `scp`, systemd and AppArmor are the real programs Debian 13 ships, and every message and log line is what a real server prints. A few things stand in for real life:

- **The users.** alice, bob and carol are accounts on `ws1`, each with an SSH key made when the lab started. You play all of them, and the office's admin too.
- **The console.** The terminal you open on `srv1` from the topology stands for sitting at the server itself: it doesn't go through the lab network.
- **AppArmor's home.** `srv1` is a container on the PYITE virtual machine (VM). As in `hardening-mac`, its profiles live in its own AppArmor namespace in the VM's kernel, and a program is started inside a profile with `aa-exec` rather than by path. Concepts says how to read its log.
- **The cards.** The animated cards are drawings of how the checks work, not captures.

## Concepts for this lab

### Two ends, two stories

An SSH failure has two witnesses, and they don't tell the same story.

- **The client** sees only what the server chose to say, and that is very little. Measured on this lab's `srv1`, a refused key login reaches the client as `Permission denied (publickey)`, and that line doesn't change with the reason.
- **The server's own log** says why.

The gap between the two is part of the design. At this point the client hasn't proved who it is, so anything the server says is said to a stranger. When a server refuses a login attempt, the protocol's failure message carries just two things: the list of methods that may still be tried, and a flag for partial success ([Request for Comments (RFC) 4252 §5.1](https://www.rfc-editor.org/rfc/rfc4252.html#section-5.1)). It has no field for a reason. The word in brackets at the end of the client's line is the first of those two, not an explanation.

The protocol document goes further. It lets a server answer for a user who doesn't exist with a made-up list of methods, as long as it never accepts any ([RFC 4252 §5](https://www.rfc-editor.org/rfc/rfc4252.html#section-5)). OpenSSH also evens out how long a failure takes, because timing can talk too: since version 7.8 every failed attempt lasts a minimum time ([OpenSSH 7.8 release notes](https://www.openssh.com/txt/release-7.8)). The first question under Further consideration asks what all this care is worth.

The cost falls on honest users and on you. Someone with a small, fixable problem gets the same answer as a stranger, and can't tell you more than "it says no". So their report is where the search starts, and the server's log is where it continues. Matching the two by time matters, because a busy server logs many people's failures side by side.

So the method is the same for every SSH ticket:

```mermaid
flowchart TD
  A["Reproduce it as the user, from ws1"] --> B["Client side: ssh -v, read what was offered and refused"]
  B --> C["Server side: journalctl -u ssh at the same moment"]
  C --> D["Check the setting the log line names with sshd -T"]
  D --> E["Fix that one thing, then run the user's own command"]
  E -->|still refused| B
```

| Question | Where to look |
|---|---|
| what did the client try, and what did the server accept? | `ssh -v srv1` as the user (`-vv` for more) |
| why did the server say no? | `journalctl -u ssh -n 20` on `srv1`, right after the attempt |
| which settings is `sshd` really using? | `sshd -T` (every setting after all files are read; `sshd -T \| grep -i NAME` for the one a log line names) |
| who is this user, and in which groups? | `id USER`, `getent group NAME` |
| which host key does the client expect, and which does the server have? | `ssh -G srv1` on `ws1` (the files it reads), `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on `srv1` |
| what did a job print? | `systemctl status UNIT`, `journalctl -u UNIT` |

`sshd -T` matters because `sshd_config` is read with its drop-in files first, and **the first value wins** (`hardening-ssh-server`). Reading the files by eye can mislead you; `sshd -T` prints what the server really uses.

The manual states the first-value rule but gives no reason for it ([sshd_config(5)](https://man.openbsd.org/sshd_config.5)). What matters in practice is that a line can be present, spelled correctly and still have no effect, because an earlier one already settled the question. A file shows what somebody wrote, and the test mode shows what the server decided. There is one limit to know: settings that apply only to some users or addresses are left out unless you name a connection to test ([sshd(8)](https://manpages.debian.org/trixie/openssh-server/sshd.8.en.html)).

### When root is told no

On Linux the classic permission check is the owner, group and mode bits (`users-permissions-modes`). It lets root through almost everywhere.

Root's freedom is old. Traditional UNIX knew two kinds of process: privileged ones, which skip the kernel's permission checks, and all the others, which don't ([capabilities(7)](https://manpages.debian.org/trixie/manpages/capabilities.7.en.html)). In the lesson's own reasoning, that is handy when somebody has to repair a system. The weakness is that a program running as root brings the same freedom along, mistakes included.

So a `Permission denied` for a process running as root points past the mode bits, at something root doesn't override: a mandatory access control profile (`hardening-mac`). Its refusals are in the kernel log, not in the program's output.

That second kind of check asks a different question. The mode bits ask who you are, and AppArmor asks which program you are: it ties the rules to programs rather than to users ([apparmor(7)](https://manpages.debian.org/trixie/apparmor/apparmor.7.en.html)). Being root is no answer to that. The gain is that a flaw in one confined job stays inside that job's list. The cost is a second set of rules to understand, next to the mode bits you already know.

Linux has a general place for such checks, called Linux Security Modules (the fold below tells where it came from). For you, that means a refusal can come from a layer the program knows nothing about. All it receives is the ordinary error, so the explanation has to be looked up elsewhere.

<details class="deeper"><summary>Going deeper: where Linux Security Modules came from</summary>

Linux has a general place for extra access checks because several projects wanted one. After the National Security Agency (NSA) presented Security-Enhanced Linux at a kernel summit in March 2001, Linus Torvalds described a framework of hooks that any security model could use, instead of building one model in. The result, Linux Security Modules, joined the main kernel in December 2003 ([kernel documentation](https://docs.kernel.org/security/lsm.html)).

</details>

In this lab the profiles live in `srv1`'s own AppArmor namespace; `pyite-apparmor name` prints its name. The namespace sits in the VM's kernel, and is removed when the lab stops. That kernel log is shared with every other lab, so filter it by the namespace: `dmesg | grep "$(pyite-apparmor name)"`.

## Part 1 — Ticket 1: carol's key is refused

### Where to look

Carol's key and `ws1` are unchanged, so start at the server. Before `sshd` uses a public key from `authorized_keys`, it runs several checks of its own, and any one of them can turn the key down while the client still hears only `Permission denied`.

```show
title: "What sshd checks before it accepts a key"
text: "Step through a key login from ws1, one check at a time on srv1."
simplifies: "The key exchange, the encryption and the user's session after login are left out; only the server's decisions about the user and the key are drawn."
stage:
  nodes:
    ws1: {at: [40, 130], kind: server, label: "ws1 · the user's ssh"}
    pol: {at: [190, 130], icon: "📋", label: "who may log in"}
    files: {at: [340, 130], icon: "📁", label: "the user's files"}
    key: {at: [490, 130], icon: "🔑", label: "authorized_keys"}
    ok: {at: [640, 130], icon: "✅", label: "logged in"}
  links:
    - ws1-pol
    - pol-files
    - files-key
    - key-ok
tables:
  "srv1's checks":
    columns: [check, "what srv1's journal shows"]
    rows: []
simulate:
  - caption: "The login passes through srv1's checks in this order; a line is the next check. The user's name arrives first. sshd checks it against its access settings (sshd_config(5) lists them). A no here is logged with the setting's name."
    send: [{from: ws1, to: pol, label: "user", color: "#1c7ed6"}]
    tables: {"srv1's checks": {set: [["who may log in", "on a no: the setting's name"]]}}
  - caption: "Before reading authorized_keys, sshd checks the ownership and permissions on the way to it. A no here is logged with the path it didn't trust."
    send: [{from: pol, to: files, label: "key?", color: "#1c7ed6"}]
    tables: {"srv1's checks": {set: [["ownership and modes", "on a no: the path"]]}}
  - caption: "Only then does it look for the offered key in authorized_keys, and finally checks the signature the client made with the private key. A no at any of the three reaches the client as the same Permission denied; only the journal tells them apart."
    send: [{from: files, to: key, label: "signature", color: "#1c7ed6"}, {from: key, to: ok, label: "accepted", color: "#2f9e44", at: 0.6}]
    tables: {"srv1's checks": {set: [["key listed and signature valid", "on a yes: Accepted publickey for …"]]}}
```

Reproduce it as carol, and read both ends. On `ws1`:

```bash on:ws1
su - carol -c 'ssh -v -o BatchMode=yes srv1 true' 2>&1 | grep -E 'Offering|Authentications|denied'
```

```bash on:srv1
journalctl -u ssh -n 10 --no-pager
```

What the two commands do:

| Piece | Meaning |
|---|---|
| `su - carol -c '…'` | run the quoted command as carol, with her own settings and keys |
| `ssh -v` | verbose: the client prints each step of the connection, including which keys it offered |
| `-o BatchMode=yes` | never stop to ask a question (a password, a passphrase, a new host key); fail instead, as a scheduled job would |
| `srv1 true` | log in to `srv1` and run `true`, a command that does nothing, so the login is all you test |
| `2>&1 \| grep -E 'Offering\|Authentications\|denied'` | `-v` writes to the error stream, so `2>&1` joins it to the normal output; `grep` keeps only the lines about keys offered, methods the server still allows, and the refusal |
| `journalctl -u ssh -n 10 --no-pager` | on `srv1`: the last 10 lines `sshd` logged, printed without a pager |

Then compare with a user whose key works, such as alice: whatever the journal line names for carol, look at the same thing for alice. A difference between a working case and a failing one is the fastest lead.

**Predict.** The client offered the key and the server didn't accept it. Is the fault more likely in the key, in `authorized_keys`, or around them?

**Task 1.** Make carol's key login work again, and keep the server's checks as they are. Test it with **carol logs in**.

## Part 2 — Ticket 2: bob is locked out

### Where to look

Bob's key is in his `authorized_keys`, and yet he hears the same `Permission denied` as carol did. Use the same method: reproduce it as bob, read the journal line for his attempt, and follow what that line names, first in `sshd -T`, then in whatever it points to.

```bash on:ws1
su - bob -c 'ssh -o BatchMode=yes srv1 true'
```

```bash on:srv1
journalctl -u ssh -n 6 --no-pager
```

These are Part 1's commands without `-v`: bob's attempt on `ws1`, then the last 6 lines `sshd` logged on `srv1`. Run `sshd -T | grep -i NAME` for any setting a line names.

```show
title: "From one journal line to the cause"
text: "Step through the triage loop for a refused login: what each witness can tell you, and where it sends you next. A line is \"look here next\"."
simplifies: "One attempt and one log line are drawn; a real attempt can log several lines, and each is followed the same way."
stage:
  nodes:
    cli: {at: [40, 130], kind: server, label: "ws1 · the user's ssh"}
    jr: {at: [250, 40], icon: "📜", label: "srv1's journal"}
    cfg: {at: [250, 220], icon: "⚙️", label: "sshd -T"}
    obj: {at: [470, 130], icon: "🔎", label: "what the line names"}
  links:
    - cli-jr
    - jr-cfg
    - jr-obj
    - cfg-obj
tables:
  "the triage so far":
    columns: [witness, "what it tells you"]
    rows: []
simulate:
  - caption: "The client hears only Permission denied. That says the login failed, not why, so it can't be the end of the search."
    send: [{from: cli, to: jr, label: "denied", color: "#c92a2a"}]
    tables: {"the triage so far": {set: [["the client", "that it failed"]]}}
  - caption: "The journal line for the same moment names what decided: a setting, a path or a user. Read the whole line, not only its first words."
    send: [{from: jr, to: obj, label: "names it", color: "#1c7ed6"}]
    tables: {"the triage so far": {set: [["the journal", "what decided"]]}}
  - caption: "sshd -T says what that setting really is after every file is read. Then look at the thing the line named on the system itself; the fault is where the two disagree with what the user expected."
    send: [{from: jr, to: cfg, label: "setting?", color: "#1c7ed6"}, {from: cfg, to: obj, label: "compare", color: "#2f9e44", at: 0.6}]
    tables: {"the triage so far": {set: [["sshd -T and the system", "where the fault is"]]}}
```

**Predict.** More than one change would let bob in. Before you make one, ask which keeps the office's policy as agreed, and keeps dave, who left last month, out.

**Task 2.** Let bob log in with his key, keep `srv1`'s login policy as the office agreed it, and keep dave out. Test it with **bob logs in**.

## Part 3 — Ticket 3: the nightly copy stopped

### Where to look

Alice's copy runs as a systemd service under her account, with `scp -q`, and `-q` hides most of what `ssh` would print. So the journal of the job says little; run the job's command yourself, as alice, without `-q`:

```bash on:ws1
systemctl status push-report.service --no-pager
cat /usr/local/bin/push-report
su - alice -c 'scp -o BatchMode=yes report.txt srv1:/srv/inbox/test.txt'
```

- `systemctl status push-report.service --no-pager`: the service's state, its last run's exit status and its last log lines.
- `cat /usr/local/bin/push-report`: the script the service runs, so you can see the exact command.
- `su - alice -c 'scp …'`: the same kind of copy, as alice, with `BatchMode=yes` so it fails instead of asking, like the nightly job, but without `-q`, so you see every message.

```show
title: "How ssh decides it is talking to the right server"
text: "Step through the host key check at the start of every connection."
simplifies: "The key exchange that proves the server holds the private key is drawn as one step; the user's known_hosts and the system-wide list are drawn as one, and known_hosts2 is left out."
stage:
  nodes:
    c: {at: [40, 130], kind: server, label: "ws1 · alice's ssh"}
    kh: {at: [260, 40], icon: "📒", label: "~/.ssh/known_hosts"}
    s: {at: [480, 130], kind: server, label: "srv1"}
  links:
    - c-kh
    - c-s
tables:
  "the host key check":
    columns: [known_hosts says, ssh does]
    rows: []
simulate:
  - caption: "srv1 sends its public host key and proves it holds the private half."
    send: [{from: s, to: c, label: "host key", color: "#1c7ed6"}]
  - caption: "ssh looks the name up in the user's known_hosts (and the system-wide list)."
    send: [{from: c, to: kh, label: "srv1?", color: "#1c7ed6"}]
    tables: {"the host key check": {set: [["the same key", "connects"], ["no entry", "asks (or refuses in batch mode)"], ["a different key", "refuses, loudly"]]}}
  - caption: "A different key can mean the server was reinstalled, or that something else answers for its name. ssh can't tell which, so it refuses; only a check through another channel can tell."
    send: [{from: c, to: s, label: "refused", color: "#c92a2a"}]
```

How do you find out what `srv1`'s key really is, without trusting the network you are suspicious of? `hardening-ssh-keys` compared fingerprints on the server's own console.

**Predict.** Setting `StrictHostKeyChecking no` would make the job run tonight. What would it also accept from then on?

**Task 3.** Make alice's nightly copy work again, with host keys still checked. Test it with **Run alice's nightly copy now**.

## Part 4 — Ticket 4: root is denied

### Where to look

The inbox index runs as root, and yet gets `Permission denied`. Start with the job's own words, then look at how it is started, then ask the kernel:

```bash on:srv1
systemctl status inbox-index.service --no-pager
systemctl cat inbox-index.service
ls -ld /srv/inbox /var/log
dmesg | grep "$(pyite-apparmor name)" | tail -n 5
```

| Command | What it shows |
|---|---|
| `systemctl status inbox-index.service --no-pager` | the service's state and the job's last messages |
| `systemctl cat inbox-index.service` | the unit file: how the job is started, and under which profile |
| `ls -ld /srv/inbox /var/log` | the owner, group and mode bits of those two folders themselves (`-d`), not their contents |
| `dmesg \| grep "$(pyite-apparmor name)" \| tail -n 5` | the last 5 kernel log lines that name `srv1`'s namespace |

```show
title: "Two checks, and only one of them knows root"
text: "Step through a confined program, running as root, asking to open a file. The kernel asks the two checks in turn."
simplifies: "Capabilities and the details of the AppArmor rule match are left out; the two checks are drawn as one step each."
stage:
  nodes:
    p: {at: [40, 130], kind: server, label: "a confined job (root)"}
    dac: {at: [230, 130], icon: "🔢", label: "mode bits (DAC)"}
    mac: {at: [420, 130], icon: "🛡️", label: "its profile (MAC)"}
    f: {at: [610, 130], icon: "📄", label: "the file"}
  links:
    - p-dac
    - dac-mac
    - mac-f
tables:
  "two answers":
    columns: [check, "root?", answer]
    rows: []
simulate:
  - caption: "First, discretionary access control (DAC), the owner, group and mode bits: root passes almost always."
    send: [{from: p, to: dac, label: "open", color: "#1c7ed6"}]
    tables: {"two answers": {set: [["mode bits", "passes", "yes"]]}}
  - caption: "Only if DAC said yes, mandatory access control (MAC), the profile: it allows only what is listed in it, whoever the user is. Not listed means no, and the kernel logs a DENIED line naming the profile, the path and the access asked for."
    send: [{from: dac, to: mac, label: "yes, next", color: "#1c7ed6"}]
    tables: {"two answers": {set: [["profile", "doesn't matter", "only if listed"]]}}
  - caption: "Both must say yes, so the open fails. The program sees only Permission denied; the reason, and which rule is missing, is in the kernel log."
    send: [{from: mac, to: f, label: "no", color: "#c92a2a"}]
```

Read every field of the `DENIED` line: `profile=`, `name=`, `operation=` and `requested_mask=` together say what the job tried and which rule is missing. Compare with the profile in `/etc/apparmor.d/`.

**Predict.** Switching the profile to complain mode would make the job work. What would the profile then stop doing for the rest of the system?

**Task 4.** Make the inbox index run again, with its profile still in enforce mode and allowing no more than the job needs. Test it with **Index the inbox now**.

## Summary

- A refused login has two witnesses: the client hears very little, by design, and the server's own log says why.
- Every ticket starts the same way: run the user's own command, then read the log that matches it by time.
- The settings files show what somebody wrote; sshd's test mode shows what the server decided to use.
- Comparing a working case with a failing one is the fastest lead.
- The permission bits let root through almost everywhere, so a refusal for root points at a different kind of check.
- AppArmor ties its rules to programs, not to users, and its refusals are in the kernel log rather than in the program's output.
- A fix is finished when the user's own command works and the policy is as strict as before.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Verbose mode | The client prints each step of the connection, including the keys it offers | Part 1 |
| Batch mode | Never stop to ask a question; fail instead, as a scheduled job would | Part 1 |
| Drop-in file | An extra settings file that sshd reads before the rest of its main file | Two ends, two stories |
| First value wins | sshd keeps the first value it finds for a setting and ignores later ones | Two ends, two stories |
| Test mode | sshd prints every setting it really uses, after all files are read | Two ends, two stories |
| Mandatory access control | Rules the system enforces that root doesn't override | When root is told no |
| Policy namespace | A separate set of AppArmor profiles, here one for srv1 | When root is told no |

## Verify

```console
labctl check hardening-troubleshooting
```

For each ticket, run the user's own command from **Tests** once more: the ticket is closed when *their* command works.

## Further consideration

1. Tickets 1 and 2 both reached the client as the same `Permission denied (publickey)`. What would a stranger trying names and keys learn if `sshd` told the client the real reason?
2. For each ticket there was a quick fix that weakens the policy. Write them down. Which of them would anyone have noticed a month later?
3. Servers get rebuilt. How would the office make a rebuild painless for every user's jobs without giving up host key checks?

## Reference

- [sshd(8)](https://man.openbsd.org/sshd.8): authentication, `authorized_keys` and the checks `sshd` makes before it accepts a key
- [sshd_config(5)](https://man.openbsd.org/sshd_config.5): every setting `sshd -T` prints, and the rule that the first value wins
- [RFC 4252](https://www.rfc-editor.org/rfc/rfc4252.html), The Secure Shell Authentication Protocol, [§5](https://www.rfc-editor.org/rfc/rfc4252.html#section-5) and [§5.1](https://www.rfc-editor.org/rfc/rfc4252.html#section-5.1): what a refused client is told (Introduction, Concepts)
- [OpenSSH 7.8 release notes](https://www.openssh.com/txt/release-7.8): a minimum time for every failed attempt (Concepts)
- [sshd(8), Debian 13](https://manpages.debian.org/trixie/openssh-server/sshd.8.en.html): the extended test mode and its limit (Concepts)
- [capabilities(7)](https://manpages.debian.org/trixie/manpages/capabilities.7.en.html): privileged processes skip permission checks (Concepts)
- [apparmor(7)](https://manpages.debian.org/trixie/apparmor/apparmor.7.en.html): rules tied to programs, not users (Concepts)
- [Linux Security Modules](https://docs.kernel.org/security/lsm.html), kernel documentation, Stephen Smalley, Timothy Fraser and Chris Vance: where the framework came from (Concepts)
- [ssh(1)](https://man.openbsd.org/ssh.1) and [ssh_config(5)](https://man.openbsd.org/ssh_config.5): `-v`, `-G`, `StrictHostKeyChecking`, `UserKnownHostsFile`, the host key check (Part 3)
- [ssh-keygen(1)](https://man.openbsd.org/ssh-keygen.1): `-l` fingerprints (Part 3)
- [scp(1)](https://man.openbsd.org/scp.1): `-q` quiet mode (Part 3)
- [apparmor.d(5)](https://manpages.debian.org/trixie/apparmor/apparmor.d.5.en.html) and [apparmor_parser(8)](https://manpages.debian.org/trixie/apparmor/apparmor_parser.8.en.html): profile rules and access modes, reloading a profile (Part 4)
- [aa-exec(8)](https://manpages.debian.org/trixie/apparmor/aa-exec.8.en.html): starting a program in a profile and a namespace (Part 4)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `EnvironmentFile=` (Part 4)
