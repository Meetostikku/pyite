# Eradicate and recover: remove it all, close the way in, watch

## Before you start

- `soc-incident-evidence`: the evidence of IR-1 is collected, hashed and logged in `/srv/evidence/IR-1` on `siem`.
- `hardening-ssh-server` if `sshd_config` and `sshd -T` are new to you.
- Basics assumed: that a public key in an account's authorized keys file lets its owner log in, and that
  systemd units start programs.

## Scenario

The evidence is safe. Now `srv1` must be cleaned and brought back. The intruder left four things: a
timer, the service it starts, a program in `/usr/local/sbin` and a key in `deploy`'s `authorized_keys`.
The way in is still open too: Secure Shell (SSH) takes passwords from anywhere, and `deploy` can run
anything as root. When all of that is gone, you lift the quarantine so the web site is back, and you
watch for the implant, the program the intruder left running, calling home.

| Node | Role in this lab | Addresses |
|---|---|---|
| `srv1` | the server to clean; sshd and sudo to fix | `eth1` `192.168.20.10/24` |
| `fw1` | the quarantine to lift, the command-and-control (C2) block to keep, and its counter to watch | `eth2` `192.168.20.1/24`, `eth4` `192.168.40.1/24` |
| `mon1` | uptime monitoring: proves the web site is back | `eth1` `192.168.40.30/24` |
| `siem` | the analyst; the evidence lists what to remove | `eth1` `192.168.40.10/24` |

## Concepts for this lab

### Eradication works from the evidence

**Eradication** removes every foothold the attacker left; the Cybersecurity Framework (CSF) 2.0 of the
National Institute of Standards and Technology (NIST) lists it in the Respond (RS) Function as RS.MI-02, "incidents are eradicated". It
works from a list, not from memory: everything the journal and the evidence show the intruder created.
Here, from `soc-incident-scope` and `soc-incident-evidence`:

| Foothold | Evidence | How it is removed |
|---|---|---|
| `dbus-helper.timer` | `sudo tee` in the journal; `dbus-helper.timer` collected | `systemctl disable --now`, then delete the file |
| `dbus-helper.service` | same | stop, delete the file, `systemctl daemon-reload` |
| `/usr/local/sbin/dbus-helper` | `sudo install` in the journal; its hash | delete |
| the added key | `Accepted publickey … SHA256:W0VG…` in the journal; `authorized_keys` collected | delete that one line |

After each step you check with the **system's own view**, not the file you edited: `systemctl` for
units, `ssh-keygen -lf` for keys, `sshd -T` for the SSH settings in force.

NIST's incident response guide, Special Publication (SP) 800-61 Rev. 3, spells out why the list must be complete. Eradication eliminates
persistence mechanisms and entry points: malware is deleted, breached accounts are disabled, and every
exploited vulnerability is found and mitigated. It also asks you to identify all affected hosts and
services, so that all the flaws can be fixed
([SP 800-61r3 §3.2, Table 3, RS.MI-02](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)).
A foothold that isn't on the list stays, and an intruder who kept one way back in watches you announce
the all-clear.

### Root cause: the three gaps together

The **root cause** is what made the intrusion possible, not what the intruder did after. On `srv1` it is
three gaps that only worked together:

| Gap | Fix | Why the password alone isn't enough |
|---|---|---|
| a guessable password on `deploy` | no password logins over SSH | a new password can be guessed or leaked again |
| SSH open to every account | only members of a group `ssh-users` may log in | an account nobody watches is the easiest target |
| `deploy` may run anything as root without a password | remove `/etc/sudoers.d/90-deploy` | without root, the intruder couldn't have written to `/etc/systemd/system` |

Why isn't SSH itself protection enough against the first gap? SSH was written against password sniffing
(Background), and it solved that: nobody on the path can read deploy's password. It doesn't make a weak
password strong. An attacker who guesses it over an encrypted connection gets in just as well, which is
why the fix here is to stop accepting passwords at all.

### sshd settings and their order

`sshd` reads `/etc/ssh/sshd_config`, which starts with `Include /etc/ssh/sshd_config.d/*.conf`. For most
settings the **first** value read wins, so a file in `sshd_config.d` overrides what follows in the main
file. `sshd -T` prints the settings `sshd` would really use, after every file; `sshd -t` only tests the
syntax. A reload (`systemctl reload ssh`) applies them to new connections, without dropping open ones.

| Setting | Meaning |
|---|---|
| `PasswordAuthentication no` | no logins with a password |
| `KbdInteractiveAuthentication no` | no "keyboard-interactive" logins either, the other way the Pluggable Authentication Modules (PAM) can ask for a password |
| `AllowGroups ssh-users` | only accounts in this group may log in at all |

### Recovery, and the proof it worked

**Recovery** restores the service and checks it is clean (CSF 2.0's RC.RP-05: the integrity of restored
assets is verified). Here that has two parts: `mon1` gets srv1's page again, and the implant no longer
calls home.

You keep the C2 block, so a call that still happens shows up as a rising drop counter on `fw1`. A
counter that **stands still** over several timer periods is the proof.

The guide's recommendations for that outcome match the two checks this lab makes: check
restored assets for indicators of compromise and remediate the root causes before production use, and
verify that the restoration actions were correct and adequate before putting a system back online
([SP 800-61r3 §3.2, Table 3, RC.RP-05](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)).
Bringing srv1's page back is the easy half. Proving the implant is gone and the way in is closed is the
half that stops a second incident.

## Part 1 — Remove every foothold

### See it

```show
title: Four footholds, removed in an order that sticks
text: "Step through Task 1's commands on srv1: each column is one command, each row one foothold."
simplifies: "Six of Task 1's commands; reset-failed and the check with ls are left out. Rows are dbus-helper.timer, dbus-helper.service, /usr/local/sbin/dbus-helper and the key."
scene:
  type: lanes
  from: "soc-incident-eradicate-recover, Task 1 on srv1"
  lanes: [{timer: the timer}, {svc: the service}, {prog: the program}, {key: "deploy's new key"}]
  slots: [{disable: disable --now timer}, {stop: stop service}, {rm: rm units + program}, {reload: daemon-reload}, {grep: grep -v the key}, {check: list-units}]
start:
  mark: {timer.disable: {text: active, tone: bad}, svc.stop: {text: every 20 s, tone: bad}, prog.rm: {text: present, tone: bad}, key.grep: {text: present, tone: bad}}
simulate:
  - caption: "systemctl disable --now dbus-helper.timer stops the timer and removes its link from timers.target. Nothing can start the service again, now or at the next boot."
    pins: {now: disable}
    mark: {timer.disable: {text: "stopped, disabled", tone: ok}}
  - caption: "systemctl stop ends a run of the service that may still be going."
    pins: {now: stop}
    mark: {svc.stop: {text: stopped, tone: ok}}
  - caption: "rm -f deletes both unit files and the program in /usr/local/sbin."
    pins: {now: rm}
    mark: {timer.rm: {text: file gone, tone: ok}, svc.rm: {text: file gone, tone: ok}, prog.rm: {text: gone, tone: ok}}
  - caption: "systemctl daemon-reload rereads the unit files, so systemd forgets the two deleted units."
    pins: {now: reload}
    mark: {timer.reload: {text: forgotten, tone: ok}, svc.reload: {text: forgotten, tone: ok}}
  - caption: "Last, grep -v keeps every line of authorized_keys except the one with the key whose fingerprint, SHA256:W0VG…, is in the journal's Accepted publickey lines."
    pins: {now: grep}
    mark: {key.grep: {text: line removed, tone: ok}}
  - caption: "systemctl list-units --all 'dbus-helper*' prints nothing: no unit is left to start, and nothing sends to 203.0.113.99 any more."
    pins: {now: check}
    mark: {timer.check: {text: none, tone: ok}, svc.check: {text: none, tone: ok}}
```

### Do it

**Task 1.** On `srv1`, remove the timer, the service, the program and the attacker's key.

Match the key first. `ssh-keygen -lf` prints the fingerprint of each key in a file:

```bash on:srv1
ssh-keygen -lf /home/deploy/.ssh/authorized_keys
```

```text
256 SHA256:W0VGHqdpJm9nwj9sT/P58bo7P8YFHf4Yxv0k0Xbj9tI deploy@build-runner (ED25519)
```

The fields are the key size in bits, its fingerprint, the comment (which anyone can write: this one
pretends to be a build machine) and the key type. The fingerprint is the one in the journal's `Accepted
publickey` lines: this is the intruder's key. Now remove everything:

```bash on:srv1
systemctl disable --now dbus-helper.timer
systemctl stop dbus-helper.service
rm -f /etc/systemd/system/dbus-helper.timer /etc/systemd/system/dbus-helper.service /usr/local/sbin/dbus-helper
systemctl daemon-reload
systemctl reset-failed
grep -v 'AAAAC3NzaC1lZDI1NTE5AAAAIBZMHFSuuPY9tP5E8ZzUNITjANa0dEsh+B+J+d/HIml7' /home/deploy/.ssh/authorized_keys > /tmp/ak; cat /tmp/ak > /home/deploy/.ssh/authorized_keys; rm /tmp/ak
```

| Command | Meaning |
|---|---|
| `disable --now` | remove the unit's link from `timers.target` and stop it now |
| `daemon-reload` | reread unit files: the deleted units disappear from systemd |
| `reset-failed` | forget units that ended in a failed state |
| `grep -v 'KEY'` | every line **except** the one holding the key's base64 body |
| `cat /tmp/ak > …` | write back into the same file, keeping its owner and permissions |

Check with systemd's own view:

```bash on:srv1
systemctl list-units --all --no-legend 'dbus-helper*'
ls /usr/local/sbin
```

The first prints nothing; `/usr/local/sbin` has only the lab's own `pyite-*` helpers.

### What happened

Four commands removed what the intruder installed in under three seconds. The order mattered a little:
with the timer stopped first, nothing could start the service again halfway through. The file was rewritten
with `cat >` rather than replaced, which keeps the file's owner `deploy` and its permissions.

```quiz
question: "Why match the key by its fingerprint instead of deleting the line whose comment says deploy@build-runner?"
choices:
  - text: "The comment is free text the intruder chose; the fingerprint is computed from the key itself"
    correct: true
    why: "Anyone can write any comment. The fingerprint in sshd's log ties the login to one exact key."
  - text: "ssh-keygen can't read comments"
    why: "It prints them, third field. They just can't be trusted."
  - text: "Deleting by comment would also delete analyst's key"
    why: "analyst's key is in analyst's own file; the reason is that comments prove nothing."
```

## Part 2 — Close the way in

### See it

```show
title: Three gaps, three fixes
text: "Step through Task 2: each gap, the setting that closes it, and the line that proves it."
simplifies: "The proof is the output of sshd -T and sudo -l from this lab's run; the config file's Include order and the reload are left out."
scene: {type: table, from: "soc-incident-eradicate-recover, Task 2 on srv1 (sshd -T, sudo -l)"}
tables:
  "srv1: the way in":
    columns: [gap, setting, verified]
    rows:
      - [password logins, "", ""]
      - [any account may log in, "", ""]
      - [deploy runs anything as root, "", ""]
start:
  mark: {"srv1: the way in": {password logins: bad, any account may log in: bad, deploy runs anything as root: bad}}
simulate:
  - caption: "Before: a guessed password gets a shell, and sudo turns it into root. All three gaps are open."
  - caption: "PasswordAuthentication no and KbdInteractiveAuthentication no in 10-ir1.conf: sshd no longer asks for a password, in either of its two ways."
    tables: {"srv1: the way in": {set: [[password logins, "PasswordAuthentication no", "passwordauthentication no"]]}}
    mark: {"srv1: the way in": {password logins: ok}}
  - caption: "AllowGroups ssh-users: even an account with a valid key is refused unless it is in the group. analyst is; deploy isn't."
    tables: {"srv1: the way in": {set: [[any account may log in, "AllowGroups ssh-users", "allowgroups ssh-users"]]}}
    mark: {"srv1: the way in": {any account may log in: ok}}
  - caption: "rm /etc/sudoers.d/90-deploy: if deploy were ever used again, it would stay an ordinary user. sudo -l -U deploy says so."
    tables: {"srv1: the way in": {set: [[deploy runs anything as root, "rm sudoers.d/90-deploy", "not allowed to run sudo"]]}}
    mark: {"srv1: the way in": {deploy runs anything as root: ok}}
  - caption: "Each gap is closed on its own, so a single mistake in the future no longer opens all three."
```

### Do it

**Task 2.** On `srv1`, allow SSH only with keys and only for members of `ssh-users` (with `analyst` in
it), and take away `deploy`'s sudo.

```bash on:srv1
groupadd ssh-users
usermod -aG ssh-users analyst
printf '%s\n' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'AllowGroups ssh-users' > /etc/ssh/sshd_config.d/10-ir1.conf
rm /etc/sudoers.d/90-deploy
sshd -t && systemctl reload ssh
```

| Command | Meaning |
|---|---|
| `usermod -aG ssh-users analyst` | add (`-a`) the group to analyst's supplementary groups (`-G`), keeping the others |
| `10-ir1.conf` | read early through the `Include` line, so its values win |
| `sshd -t && …` | reload only if the configuration's syntax is valid; a broken file would otherwise stop new logins |

```bash on:srv1
sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|allowgroups) '
sudo -l -U deploy
```

```text
passwordauthentication no
kbdinteractiveauthentication no
allowgroups ssh-users
User deploy is not allowed to run sudo on srv1.
```

From `siem`, `ssh srv1 id` still works: `analyst` logs in with its key and is in `ssh-users`.

### What happened

`sshd -T` prints names in lower case, with the value in force after every file. The reload applied the new
settings to new connections; your open sessions stayed. `deploy` is still locked and expired from
`soc-incident-contain`; with these fixes, unlocking it later for the pipeline wouldn't reopen the hole.

```quiz
question: "Someone suggests only changing deploy's password to a long random one. What remains open?"
choices:
  - text: "Passwords still work over SSH for every account, and deploy still has root through sudo"
    correct: true
    why: "The next weak password on any account is the next way in, and any compromise of deploy is root at once."
  - text: "Nothing: a long random password can't be guessed"
    why: "It can't be guessed easily, but it can leak (a script, a pipeline log), and other accounts keep their passwords."
  - text: "The intruder's key, since a password change removes keys"
    why: "A password change doesn't touch authorized_keys. You removed the key in Task 1."
```

## Part 3 — Recover, and watch

### See it

```show
title: mon1's checks reaching srv1 again
text: "Press Live. Before Task 3 nothing from mon1 reaches srv1; after it, mon1's probe arrives every 30 seconds."
live:
  link: srv1:eth1
  filter: tcp port 80
  label: mon1 probe
  color: "#2b8a3e"
tables:
  "fw1: forward chain":
    columns: [rule, state]
    rows:
      - ["to @c2: count, log, drop", kept]
      - ["jump quarantine (srv1 in and out)", active]
simulate:
  - caption: "Before Task 3, srv1 is still in quarantine, and mon1's check of the web site is dropped at fw1."
    send: [{path: [mon1, sw1, fw1, srv1], label: "HTTP :80", color: "#e8590c", drop: quarantine}]
  - caption: "You delete the two jump rules, then the quarantine chain, in that order: a chain a rule still jumps to can't be deleted."
    tables: {"fw1: forward chain": {set: [["jump quarantine (srv1 in and out)", deleted]]}}
  - caption: "mon1's next check reaches srv1, and curl prints 200."
    send:
      - {path: [mon1, sw1, fw1, srv1], label: "HTTP :80", color: "#2b8a3e"}
      - {path: [srv1, fw1, sw1, mon1], label: 200 OK, color: "#2b8a3e", at: 2.2}
  - caption: "The C2 block stays. With the implant gone, nothing tries 203.0.113.99, so the drop counter reads the same 45 seconds later: that steady number is the watch that says recovery is done."
    ports: {fw1:eth5: {text: "@c2 drop", tone: bad}}
```

### Do it

**Task 3.** On `fw1`, lift the quarantine and keep the C2 block. Then show that the C2 drop counter stands
still.

Rules are deleted by their **handle**, a number nftables gives each rule, shown with `-a`:

```bash on:fw1
nft -a list chain inet fw forward
```

```text
		ip daddr @c2 counter packets 16 bytes 960 log prefix "IR-1 c2 " group 1 drop # handle 3
		ip saddr 192.168.20.10 jump quarantine # handle 9
		ip daddr 192.168.20.10 jump quarantine # handle 10
```

Your handles will differ: use the ones your output shows. Delete the two `jump` rules, then the chain:

```bash on:fw1
nft delete rule inet fw forward handle 9
nft delete rule inet fw forward handle 10
nft delete chain inet fw quarantine
```

A chain that a rule still jumps to can't be deleted, so the order matters. Then check both outcomes:

```bash on:mon1
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.20.10/
```

```bash on:fw1
nft list chain inet fw forward | grep -o 'packets [0-9]*'; sleep 45; nft list chain inet fw forward | grep -o 'packets [0-9]*'
```

`curl` prints `200`. The counter shows the same number twice: for 45 seconds, more than two periods of
the implant's 20-second timer, nothing tried to reach 203.0.113.99. Run **fw1: beacon drops** from
**Tests** a few minutes later: still the same number.

### What happened

The web site is back for everyone, and `srv1` is still unable to reach the C2 address. In this lab the
counter rose with every timer run while the implant existed, and not once after Task 1. Recovery is not done when the service comes up; it is done when the watch you chose
shows the attack has stopped. For IR-1, the watch is this counter, plus the alerts that already caught
the intrusion once.

```quiz
question: "Why keep the C2 block after eradication, instead of removing every IR-1 rule?"
choices:
  - text: "A still counter is proof nothing calls home, and a missed second implant would be stopped and seen"
    correct: true
    why: "Without the rule, a second foothold you missed would reach c2 unnoticed. With it, a rising counter shows it at once."
  - text: "Removing the set would break fw1's other rules"
    why: "The set is used only by this rule; the reason to keep it is the watch it gives you."
  - text: "Because recovery forbids changing the firewall"
    why: "You did change it: the quarantine is gone. The block stays for a reason, not by rule."
```

## Summary

- Eradication works from a list built from the evidence. A foothold that isn't on the list stays.
- You removed four footholds: a timer, its service, a program and an added key, with the timer stopped
  first so that nothing could start again halfway.
- You matched the intruder's key by its fingerprint, because anyone can write any comment on a key.
- The root cause is what made the intrusion possible. Here it was three gaps that only worked together:
  a guessable password, SSH open to every account, and full root rights without a password.
- An encrypted connection doesn't make a weak password strong, so the fix was to stop accepting
  passwords over SSH.
- Check each change in the system's own view, not in the file you edited.
- You lifted the quarantine, kept the block, and showed that its counter stands still.
- Recovery is done when the watch you chose shows the attack has stopped, not when the service comes
  back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Eradication | Removing every foothold the attacker left | Concepts for this lab |
| Foothold | Anything the intruder left that lets them stay or return | Concepts for this lab |
| Root cause | What made the intrusion possible, not what the intruder did after | Concepts for this lab |
| Effective setting | The value the SSH server would really use, after every file is read | Concepts for this lab |
| Recovery | Restoring the service and checking it is clean | Concepts for this lab |
| Fingerprint | The short identifier that matches a key to the journal's login lines | Part 1 |
| Rule handle | The number nftables gives each rule, used to delete it | Part 3 |
| Watch | The check, over time, that shows nothing calls home anymore | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check soc-incident-eradicate-recover
```

## Security lens

- An intruder with root may have left more than you found: a second timer, a cron job, a changed binary.
  On a real server, rebuilding from a known-good image and restoring data is safer than cleaning; the
  evidence then tells you which data and settings to trust.
- `AllowGroups` is a list of who may log in, kept in one file. Review it at every change of staff, and
  alert on changes to `/etc/ssh/sshd_config.d`.
- The C2 address will change for the next attack. Egress filtering on `fw1` (srv1 may reach only what it
  needs) would have stopped this implant without knowing its address; it is in the lessons-learned actions.

## Further consideration

1. How long would you keep watching the counter before declaring recovery (RC.RP-06), and what would you
   want to have seen in that time?
2. The build pipeline used `deploy` with a password and full sudo. What would a safer design for the
   pipeline look like, and who would have to agree to it?

## Background

**Why SSH was written.** Tatu Ylönen wrote SSH after he found a password-sniffer attack in his
university network in Helsinki ([Ylönen, "The new skeleton key",
2013](https://web.archive.org/web/20170820162632/https://www.scmagazineuk.com/the-new-skeleton-key-changing-the-locks-in-your-network-environment/article/545848/)).
It was first published on the Internet in July 1995, and he wrote in 1996 that it was intended as a
replacement for rsh, rlogin, rcp, rdist and telnet ([Ylönen, "SSH - Secure Login Connections over the
Internet",
1996](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.html)).

## Reference

- [NIST CSWP 29, CSF 2.0](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): RS.MI-02, RC.RP-05 and RC.RP-06 (Concepts, Further consideration)
- [NIST SP 800-61 Rev. 3](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf), §3.2, Table 3: RS.MI-02, eliminating persistence mechanisms and entry points, identifying all affected hosts; RC.RP-05, checking restored assets for indicators of compromise and verifying the restoration before going online (Concepts)
- [T. Ylönen, The new skeleton key, a magazine opinion piece (2 April 2013)](https://web.archive.org/web/20170820162632/https://www.scmagazineuk.com/the-new-skeleton-key-changing-the-locks-in-your-network-environment/article/545848/):
  his own account of discovering a password sniffer attack in his university network in Helsinki and
  writing SSH (Background)
- [T. Ylönen, SSH - Secure Login Connections over the Internet, Sixth Security Symposium paper
  (1996)](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.html):
  first published July 1995; intended to replace rsh, rlogin, rcp, rdist and telnet (Background)
- [systemctl(1)](https://manpages.debian.org/trixie/systemd/systemctl.1.en.html): `disable --now`, `daemon-reload`, `reset-failed`, `list-units` (Part 1)
- [ssh-keygen(1), `-l` and `-f`](https://manpages.debian.org/trixie/openssh-client/ssh-keygen.1.en.html) and [sshd(8), AUTHORIZED_KEYS FILE FORMAT](https://manpages.debian.org/trixie/openssh-server/sshd.8.en.html): fingerprints and key lines (Part 1)
- [sshd_config(5)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html): `PasswordAuthentication`, `KbdInteractiveAuthentication`, `AllowGroups`, `Include`, first value wins (Concepts, Part 2); [sshd(8), `-t` and `-T`](https://manpages.debian.org/trixie/openssh-server/sshd.8.en.html)
- [sudoers(5)](https://www.sudo.ws/docs/man/sudoers.man/) and [sudo(8), `-l -U`](https://www.sudo.ws/docs/man/sudo.man/): the pipeline's rule and listing another user's rights (Part 2)
- [usermod(8)](https://manpages.debian.org/trixie/passwd/usermod.8.en.html): `-a -G` (Part 2)
- [nftables wiki: simple rule management](https://wiki.nftables.org/wiki-nftables/index.php/Simple_rule_management): handles and deleting rules and chains (Part 3)
- [curl(1), `-w`](https://curl.se/docs/manpage.html): `%{http_code}` (Part 3)
