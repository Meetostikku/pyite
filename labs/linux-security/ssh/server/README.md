# The SSH server: keys only, no root

## Introduction

**What this lab is about.** Secure Shell (SSH) encrypts a login across an untrusted network; `hardening-ssh-keys` told where it came from and gave Alice a key. This lab turns to the other end of the connection: `sshd`, the SSH server, and the settings that decide who may log in, and how. As the primer `hardening-primer` puts it, every account that accepts a password over the network is a lock that an attacker can try to guess. A key only helps once the server stops taking passwords.

**Where the defaults came from.** The rule for root has changed once already. Until version 7.0, in August 2015, OpenSSH let root log in with a password unless you changed it. That release switched to the present value, and also gave it a clearer name, since the old one, "without-password", could be misread ([OpenSSH 7.0 release notes](https://www.openssh.com/txt/release-7.0)). Read "without-password" quickly and it sounds as if root needs no password at all.

**Where this lab fits.** This is lab 2 of the series `hardening-ssh`. "Lab 1" in the text is `hardening-ssh-keys`, the lab on SSH keys. After this one, `hardening-ssh-fail2ban` bans addresses that keep failing, and "lab 4", `hardening-ssh-transfer-tunnels`, copies files and forwards ports through the server you harden here.

## Before you start

- `hardening-ssh-keys`: Alice's key pair and `authorized_keys` on `srv1`. Her key must work before you turn passwords off.
- `users-accounts-groups`: `groupadd`, `usermod -aG` and `id`.
- **systemd services**: a unit file says how a service starts and reloads, and the journal keeps its log lines.

## Scenario

Alice now logs in to `srv1` with her key. But `srv1` still takes passwords from anyone who tries, and root can log in with a password too. The installer of an old backup product set that up years ago.

In this lab you harden `srv1`'s SSH server in three steps:

1. Find out which of its settings files really sets each rule, and turn off passwords and root logins in a file that wins.
2. Reload the server without locking yourself out.
3. Let only one group log in at all.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `ws1` | Linux (Debian 13, systemd) | Alice's workstation, the SSH client | `eth1` `192.168.1.20/24` |
| `sw1` | Linux bridge | the office switch | — |
| `srv1` | Linux (Debian 13, systemd) | the office server, whose SSH server you harden | `eth1` `192.168.1.10/24` |
| `bast1` | Linux (Debian 13, systemd) | the jump host (lab 4) | `eth1` `192.168.1.30/24`, `eth2` `10.0.2.1/24` |
| `db1` | Linux (Debian 13, systemd) | the database server on the back local area network (LAN) (lab 4) | `eth1` `10.0.2.10/24` |

You change `srv1` as `root` in a terminal on `srv1`, and test from `ws1` as Alice (`su - alice`) or as `root` there. Passwords, for the tests only: Alice and Bob `tulip-meadow-42`; root on `srv1` `vendor-setup-1`.

**What's real here.** The machines are containers: small Linux systems that share one virtual machine. The SSH server is not simulated: `sshd`, `systemctl` and the log are the real OpenSSH and systemd of Debian 13. Four things stand in for real life:

- **The vendor.** "BackupPro" is invented. The lab's start-up script wrote its file, `10-vendor.conf`, to play the part of a file a product's installer left behind.
- **Your safety session.** The `srv1` terminal is opened by the lab platform, not over SSH, so here you can't truly lock yourself out. It plays the part of the one session you keep open on a real server (Part 2).
- **Bob.** Bob has an account on `srv1` only, so in Part 3 he tries from `srv1` itself.
- **The cards.** The animated cards are drawings, not captures.

## Concepts for this lab

### Where sshd reads its settings

`sshd` reads `/etc/ssh/sshd_config` when it starts, and Debian's copy begins with one line that pulls in a whole folder:

```text
Include /etc/ssh/sshd_config.d/*.conf
```

`Include` reads the matching files in lexical (alphabetical) order, at the place the line stands (sshd_config(5)).

A **drop-in** is a small file in such a folder that adds or changes a few settings. A package or an administrator never has to edit the main file. And an upgrade that replaces the main file leaves their changes alone.

The problem it solves is several owners for one file. The package wrote the main file, you have your rules, and a product's installer wants its own. If all three edit the same text, an upgrade has to guess whose lines to keep. With a folder, each owner has a file. The cost is the one this lab is built on: no single file tells you the outcome any more, and somebody else's file can take part without your noticing.

The keyword is fairly recent. The server learned to include other files in OpenSSH 8.2, released in February 2020 ([release notes](https://www.openssh.com/txt/release-8.2)). On an older server, look for everything in the main file.

### The first value wins

For most keywords, **sshd uses the first value it reads** and ignores later ones (sshd_config(5): "Unless noted otherwise, for each keyword, the first obtained value will be used."). That is the opposite of most programs, where the last line wins.

It's like a queue for one seat: whoever gets there first sits down, and everyone after is turned away without a word. Two rules follow:

- The `Include` line comes first, so any drop-in beats the main file.
- Among drop-ins, `00-…` beats `10-…`, which beats `50-…`.

Why this way round? The server's manual states the rule without a reason. The client's manual, which has the same rule, draws the practical consequence: put the specific settings near the beginning and the general defaults at the end ([ssh_config(5) in Debian 13](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html)). Read that way, the main file is the list of defaults, and whatever is read before it is an exception.

"Most keywords" is there for a reason. A few collect their values instead. The allow and deny lists that you meet in Part 3 are of this kind: each further line adds to the list ([sshd_config(5) in Debian 13](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html)). So a second file can't cancel such a list, but it can make it longer.

### Seeing what sshd will really do

Reading the files and working out the result in your head goes wrong. Two options of `sshd` itself do it for you (sshd(8)):

| Command | What it does |
|---|---|
| `sshd -t` | reads every file and reports errors, nothing else; silent when they are fine |
| `sshd -T` | reads every file and prints the result: every keyword, in lower case, with the value it will use |

The two answer different questions. The first asks whether the files make sense, and it is safe to run at any time because it changes nothing. The second asks what they mean once they are put together. A file can pass the first and still be wrong in the second: a typing mistake is an error, but a rule that loses to another file isn't.

### The rules this lab changes

| Keyword | Value with no drop-ins | What it controls |
|---|---|---|
| `PasswordAuthentication` | `yes` | the `password` method: the client sends the password inside the encrypted connection |
| `KbdInteractiveAuthentication` | `no` (set in Debian's file) | `keyboard-interactive`: the server asks questions, and a password is usually one of them. On Debian the questions come from Pluggable Authentication Modules (PAM), the Linux login framework |
| `PermitRootLogin` | `prohibit-password` | root may log in with a key but not with a password; `no` refuses root whatever the method |
| `AllowGroups` | (not set: everyone) | only members of the listed groups may log in |

Why are there two methods that both ask for a password? The plain one is fixed: the client knows it is asking for a password. The other was designed so that the client doesn't need to know what it is asking for. The server sends questions and the client shows them, so a server can add one-time codes, for example, without anyone updating the clients ([Request for Comments (RFC) 4256 §2](https://www.rfc-editor.org/rfc/rfc4256.html#section-2)).

For you, this flexibility has a catch. If the server's question is "Password:", you have a second way in for passwords, and closing the first leaves it open. That is why the lab sets both, even though Debian's file already turns one off.

The root default hasn't always been this strict: older versions let root log in with a password (see Introduction).

Turning both password methods off leaves `publickey`, which Alice set up in lab 1.

Alice's key works already, so it is fair to ask what turning passwords off adds. An attacker doesn't have to use the method you prefer. The standard puts it in one sentence: authentication is no stronger than the weakest combination allowed ([RFC 4251 §9.4](https://www.rfc-editor.org/rfc/rfc4251.html#section-9.4)). A good key next to a guessable password is protected by the password.

Root login is refused even with a key. If people logged in as root, the log would name the account, not the person. For a key login it would add the key's fingerprint, and you would have to match that to a person yourself. Instead, administrators log in as themselves and use `sudo`, which logs each command with their name (`users-accounts-sudo`).

## Part 1 — Which file wins

### The idea

Root can log in to `srv1` with a password. Before you change anything, find out why: which file says so, and what `sshd` makes of all the files together.

### See it

From `ws1`, as `root`, try it. `ssh root@srv1 whoami` logs in to `srv1` as `root` and runs `whoami`, which prints the account you are. Check and accept `srv1`'s host key as in lab 1 (this is root's own `known_hosts`, not Alice's). Then type root's password, `vendor-setup-1`:

```bash on:ws1
ssh root@srv1 whoami
```

```text
The authenticity of host 'srv1 (192.168.1.10)' can't be established.
ED25519 key fingerprint is SHA256:FwDZ+Hvrr0bulK2H+gsT5ygfs8qeU0BDmGOS6oq3mzI.
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
Warning: Permanently added 'srv1' (ED25519) to the list of known hosts.
root@srv1's password:
root
```

The last line, `root`, is `whoami`'s answer: a password login as root works. Now find out why. On `srv1`, read the files and what `sshd` makes of them:

```bash on:srv1
ssh -V
grep -nE '^[^#]' /etc/ssh/sshd_config
ls /etc/ssh/sshd_config.d
cat /etc/ssh/sshd_config.d/*.conf
sshd -T | grep -E '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '
```

| Command | What it shows |
|---|---|
| `ssh -V` | the OpenSSH version |
| `grep -nE '^[^#]' /etc/ssh/sshd_config` | the main file's lines that start with anything but `#`: the settings, without comments or blank lines; `-n` adds line numbers |
| `ls /etc/ssh/sshd_config.d` | the drop-ins |
| `cat /etc/ssh/sshd_config.d/*.conf` | what every drop-in says |
| `sshd -T \| grep -E '^(…) '` | the result `sshd` works out, kept to the three keywords whose names the pattern lists (`\|` means "or"; `-E` lets `grep` read that pattern) |

```text
OpenSSH_10.0p2 Debian-7+deb13u4, OpenSSL 3.5.10 1 Dec 2026
12:Include /etc/ssh/sshd_config.d/*.conf
64:KbdInteractiveAuthentication no
87:UsePAM yes
92:X11Forwarding yes
96:PrintMotd no
114:AcceptEnv LANG LC_* COLORTERM NO_COLOR
117:Subsystem	sftp	/usr/lib/openssh/sftp-server
10-vendor.conf
# Added by the BackupPro installer so its support team can log in.
PermitRootLogin yes
PasswordAuthentication yes
permitrootlogin yes
passwordauthentication yes
kbdinteractiveauthentication no
```

Read it in four pieces:

- **The version.** OpenSSH 10.0, as Debian 13 packages it.
- **The main file.** Line 12 is the `Include`, before any setting. The main file never mentions `PermitRootLogin`, so on its own the default, `prohibit-password`, would refuse a root password.
- **The drop-ins.** There is one, `10-vendor.conf`, and it says `yes` to root logins and to passwords.
- **The result.** The vendor's drop-in is read first, so `sshd -T` reports its `yes` for both. `kbdinteractiveauthentication no` comes from line 64 of the main file, since no drop-in sets it.

**Predict.** If you put your rules in a new file called `50-hardening.conf` and leave the vendor's file where it is, what will `sshd -T` say about `permitrootlogin`?

**Task 1.** On `srv1`, write the office's rules into `/etc/ssh/sshd_config.d/50-hardening.conf` and look at the result. Then give the file a name that is read first, remove the vendor's file, and look again. The `cat > FILE <<'EOF'` line writes every line up to `EOF` into the file:

```bash on:srv1
cat > /etc/ssh/sshd_config.d/50-hardening.conf <<'EOF'
# Office SSH policy: keys only, never root.
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
sshd -T | grep -E '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '
mv /etc/ssh/sshd_config.d/50-hardening.conf /etc/ssh/sshd_config.d/00-hardening.conf
rm /etc/ssh/sshd_config.d/10-vendor.conf
sshd -T | grep -E '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '
```

### What happened

```text
permitrootlogin yes
passwordauthentication yes
kbdinteractiveauthentication no
permitrootlogin no
passwordauthentication no
kbdinteractiveauthentication no
```

The first three lines are the first `sshd -T`, with your file named `50-`. It came after the vendor's `10-`, so your `no` lost on both keywords, and nothing told you. (`kbdinteractiveauthentication no` agreed either way.)

The last three lines are the second `sshd -T`. Named `00-`, your file is read first. Removing the vendor's file as well means a later rename can't bring its `yes` back, and nobody reading the folder has to work out which file wins.

Nothing has changed for real yet. `sshd -T` reads the files now, but the running server read them when it started. Part 2 makes it read them again.

The card steps through both runs of `sshd -T`, with the file each value came from.

```show
title: "How sshd builds its settings"
text: "Step through Task 1 on srv1: your rules as 50-hardening.conf, then renamed to 00- with the vendor's file removed. sshd -T prints what sshd works out each time."
simplifies: "Output printed in this lab's README; only three keywords are followed, and Match blocks are left out. sshd -T reads the files; the running server reads them again only in Part 2."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hardening-ssh-server Task 1 on srv1 (printed in this README)"}
  - {type: table, from: "hardening-ssh-server Task 1: which file set each keyword (printed in this README)"}
tables:
  "files sshd reads, in order":
    columns: [order, file, PermitRootLogin]
    rows:
      - ["1", sshd_config line 12, "Include sshd_config.d/*.conf"]
      - ["2", 10-vendor.conf, "yes"]
      - ["3", 50-hardening.conf, "no"]
      - ["4", rest of sshd_config, "(not set)"]
simulate:
  - caption: "Line 12 of sshd_config is the Include, before any setting, so the drop-ins are read first, in alphabetical order. 10-vendor.conf sorts before your 50-hardening.conf and says yes. The first value read wins: sshd -T reports yes, and nothing warns you."
    run:
      cmd: "sshd -T | grep -E '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '"
      out: |
        permitrootlogin yes
        passwordauthentication yes
        kbdinteractiveauthentication no
      hl: {"permitrootlogin yes": bad, "passwordauthentication yes": bad}
    mark: {"files sshd reads, in order": {"2": bad, "3": muted}}
  - caption: "kbdinteractiveauthentication no comes from line 64 of the main file: no drop-in sets it, so the main file's value is the first one read."
    mark: {"files sshd reads, in order": {"2": null, "4": info}}
  - caption: "Rename your file to 00-hardening.conf, so it sorts first, and remove the vendor's file. Now your no is the first value read for both keywords."
    run:
      cmd: "mv …/50-hardening.conf …/00-hardening.conf; rm …/10-vendor.conf; sshd -T | grep -E '^(…) '"
      out: |
        permitrootlogin no
        passwordauthentication no
        kbdinteractiveauthentication no
      hl: {"permitrootlogin no": ok, "passwordauthentication no": ok}
    tables: {"files sshd reads, in order": {set: [["2", 00-hardening.conf, "no"]], del: ["3"]}}
    mark: {"files sshd reads, in order": {"2": ok, "4": null}}
  - caption: "With the vendor's file gone, a later rename can't bring its yes back, and nobody reading the folder has to work out which file wins."
```

```quiz
question: "sshd_config itself says PasswordAuthentication no, but sshd -T shows yes. Where do you look first?"
choices:
  - text: "The drop-ins in /etc/ssh/sshd_config.d, which are read before the rest of sshd_config"
    correct: true
    why: "The Include line comes first, and the first value read wins, so any drop-in beats the main file."
  - text: "The end of sshd_config, where a later line must say yes"
    why: "A later line can't change a keyword that already has a value; only an earlier one can."
  - text: "Nowhere: sshd -T shows the built-in default, not the files"
    why: "sshd -T shows the result of reading every file; the default appears only when no file sets the keyword."
```

## Part 2 — Reload without locking yourself out

### The idea

A mistake in `sshd`'s files can stop it accepting anyone. On a server you only reach over SSH, that means a trip to the console. Three habits prevent it:

1. Test the files before using them.
2. Keep one session open while you change things.
3. Test a new login before you close that session.

Each habit catches what the one before it can't. The test finds spelling mistakes, but a file that forbids your own login is perfectly valid. The open session lets you repair that, and the new login tells you whether you need to. Skip the third, and you find out the next time you connect, when the open session is long gone.

### How a reload works

`systemctl reload ssh` does two things, in the unit's `ExecReload` lines below. First it runs `sshd -t`. Then it sends `sshd` the hangup signal, SIGHUP.

`sshd` answers SIGHUP by starting itself again from scratch with the same process number, reading every file (sshd(8)). Sessions already open are separate processes. They keep the settings they started with, and only new connections meet the new rules.

That is kind to you when you make a mistake, and it has another side. If you tighten the rules because you no longer trust an account, a session that account already has open isn't affected. Reloading changes who can come in. It doesn't send anybody out.

`systemctl cat ssh` prints the `ssh` service's unit file, and `grep -E '^Exec'` keeps the lines that say what systemd runs:

```bash on:srv1
systemctl cat ssh | grep -E '^Exec'
```

```text
ExecStartPre=/usr/sbin/sshd -t
ExecStart=/usr/sbin/sshd -D $SSHD_OPTS
ExecReload=/usr/sbin/sshd -t
ExecReload=/bin/kill -HUP $MAINPID
```

| Line | When systemd runs it (systemd.service(5)) |
|---|---|
| `ExecStartPre=/usr/sbin/sshd -t` | before starting: test the files, and don't start if they're wrong |
| `ExecStart=/usr/sbin/sshd -D $SSHD_OPTS` | to start: run `sshd`; `-D` tells `sshd` not to detach and become a daemon (sshd(8)) |
| `ExecReload=/usr/sbin/sshd -t` | on reload, first: test the files; a failure stops the reload |
| `ExecReload=/bin/kill -HUP $MAINPID` | on reload, then: send SIGHUP to `sshd`'s main process |

```show
title: "A reload leaves open sessions alone"
text: "Step through reloading srv1's sshd while Alice has a session open."
simplifies: "Each session is drawn as one process; OpenSSH runs a couple per session, but they all keep the old settings."
stage:
  nodes:
    ws1: {at: [60, 150], icon: "🧑", label: "ws1"}
    sess: {at: [300, 50], kind: server, label: "Alice's open session"}
    sshd: {at: [300, 250], kind: server, label: "sshd (listener)"}
    files: {at: [540, 250], icon: "📄", label: "sshd_config.d"}
  links:
    - ws1-sess
    - ws1-sshd
    - sshd-files
simulate:
  - caption: "Alice's session is a process of its own, made when she logged in. sshd, the listener, only waits for new connections."
    ports: {ws1:sess: {text: "open", tone: ok}}
  - caption: "systemctl reload ssh runs sshd -t, which finds no errors, and sends SIGHUP to the listener."
    ports: {sshd:ws1: {text: "reloading", tone: warn}}
  - caption: "The listener starts itself again and reads every file: from now on, keys only and no root."
    send: [{from: files, to: sshd, label: "new rules", color: "#2b8a3e"}]
    ports: {sshd:ws1: {text: "publickey only", tone: ok}}
  - caption: "A new connection from ws1 meets the new rules. Alice's open session never noticed: if the new rules had locked her out, she could still fix them."
    send: [{from: ws1, to: sshd, label: "new login", color: "#1c7ed6"}]
```

**Predict.** After the reload, `ssh -o PubkeyAuthentication=no alice@srv1` tells you in brackets which methods `srv1` will try. What will be in the brackets, and what is there now?

**Task 2.** Keep a session open to `srv1` (the `srv1` terminal is fine). On `ws1`, as `root`, see which methods `srv1` offers now. On `srv1`, test the files and reload. Then try the same things from `ws1` again, and finally log in as Alice with her key.

| Part of the commands | Meaning |
|---|---|
| `-o PubkeyAuthentication=no` | don't try keys, so `ssh` runs out of methods and reports what is left (ssh_config(5)) |
| `-o BatchMode=yes` | never prompt: give up at once instead of asking for a password |
| `true` | the command to run on `srv1`; it does nothing, because only the login matters |
| `sshd -t && systemctl reload ssh` | test the files, and reload only if the test passed (`&&`) |
| `su - alice -c '…'` | run the quoted command as Alice, then come back to root |


```bash on:ws1
ssh -o PubkeyAuthentication=no -o BatchMode=yes alice@srv1 true
```

```bash on:srv1
sshd -t && systemctl reload ssh
```

(`-n` stops `ssh` from reading the rest of the block as its input.)

```bash on:ws1
ssh -n -o PubkeyAuthentication=no -o BatchMode=yes alice@srv1 true
ssh -n -o BatchMode=yes root@srv1 true
su - alice -c 'ssh alice@srv1 hostname'
```

### What happened

```text
alice@srv1: Permission denied (publickey,password).
alice@srv1: Permission denied (publickey).
root@srv1: Permission denied (publickey).
Enter passphrase for key '/home/alice/.ssh/id_ed25519':
srv1
```

Each failed `ssh` ended by listing, in brackets, the methods the server would still accept (Request for Comments (RFC) 4252 §5):

| Line | Command | What it tells you |
|---|---|---|
| `(publickey,password)` | Alice, before the reload | the old rules: keys or a password |
| `(publickey)` | Alice, after the reload | the new rules: keys only |
| `root@srv1: … (publickey)` | root, after the reload | the same answer; even a key wouldn't help root now, since `PermitRootLogin no` refuses root by any method |
| `Enter passphrase…`, `srv1` | Alice with her key | her key still works |

The server volunteers this list because it leads the conversation. It says what would be useful next, and the client picks among those in whatever order it likes ([RFC 4252 §4](https://www.rfc-editor.org/rfc/rfc4252.html#section-4)). In his 1996 paper, Ylönen gave the purpose: a server could guide a client through several steps and ask for more than one kind of proof ([Ylönen, 1996, §5.2](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/index.html)). For you it is a free test. From any machine, without logging in, you can see which doors a server has.

The last line of the table is the test that matters before you close your last session. `srv1`'s log shows the reload (`grep -iE` keeps lines that match either word, in any case):

```bash on:srv1
journalctl -u ssh --no-pager | grep -iE 'sighup|listening' | tail -n 3
```

```text
Dec 16 05:09:21 srv1 sshd[213]: Received SIGHUP; restarting.
Dec 16 05:09:21 srv1 sshd[213]: Server listening on 0.0.0.0 port 22.
Dec 16 05:09:21 srv1 sshd[213]: Server listening on :: port 22.
```

`sshd` got SIGHUP and restarted, and it is listening again on port 22 for IPv4 (`0.0.0.0`) and IPv6 (`::`). The process number is still `213`, as the reload promised.

<details class="deeper"><summary>Going deeper: the limits that apply before anyone has logged in</summary>

A server on port 22 has to talk to strangers before it knows who they are, and each stranger costs it a process and some computing. Keys only doesn't change that. So OpenSSH limits how much a stranger can use, and you have been relying on these defaults without setting them ([sshd_config(5) in Debian 13](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html)):

- **Time.** A connection that hasn't logged in after 120 seconds is closed.
- **Attempts.** One connection gets at most 6 tries, and failures are logged once half of them are used.
- **Crowds.** With 10 connections waiting to log in, the server starts to turn new ones away at random, and at 100 it refuses them all. Refusing some at random means that a flood doesn't shut everyone else out at once (the lesson's own reasoning).
- **Memory of bad behavior.** An address that keeps failing collects penalty time, 5 seconds for a connection that ends after failed logins. Once it has collected 15 seconds, the server refuses that address for a while, up to 10 minutes.

The last one arrived in OpenSSH 9.8, in July 2024, on by default, to make weak passwords harder to find and flaws in the server harder to exploit. The release notes warn about its weak spot: many honest users behind one shared address look like one client ([OpenSSH 9.8 release notes](https://www.openssh.com/txt/release-9.8)).

</details>

```quiz
question: "You reload sshd with a rule that refuses your own account. Your current session is still open. What happens to it?"
choices:
  - text: "It stays open with its old settings, so you can undo the change from it"
    correct: true
    why: "Open sessions are separate processes; a reload only changes what the listener does with new connections."
  - text: "sshd closes every session so that the new rule applies at once"
    why: "A reload restarts only the listening process; sessions it started earlier keep running."
  - text: "The reload fails because you are logged in"
    why: "Nothing checks who is logged in; only sshd -t's syntax test can stop a reload."
```

## Part 3 — Who may log in at all

### The idea

Keys only and no root still lets *every* account with a key log in. That includes accounts made for a program, or for a person who should only use the web.

An allow list turns it around. Only the groups you name may log in over SSH. A new account is shut out until someone decides otherwise.

The difference shows when somebody forgets something. With a list of who is refused, a forgotten account can log in, and nothing tells you. With a list of who is allowed, a forgotten account can't, and its owner tells you the same morning. Both lists need upkeep, but only one of them fails safely.

There are two separate questions here, and a login has to pass both. A key answers "is this really Carol?". The list answers "should Carol be logging in here?". The standard asks servers to check each of them ([RFC 4251 §9.4.3](https://www.rfc-editor.org/rfc/rfc4251.html#section-9.4.3)).

### How sshd decides

Four keywords make such lists: `AllowUsers`, `AllowGroups`, `DenyUsers` and `DenyGroups`. `sshd` checks them when the client says which user it is, before any authentication method runs (sshd_config(5)).

With `AllowGroups ssh-users`, a user who is not in the group `ssh-users` is refused however good their key. `sshd` logs why.

Naming a group instead of people keeps two jobs apart. The server's file says what the rule is and rarely changes. The group says who it covers, and can change every week without anyone touching or reloading the SSH server.

```show
title: "AllowGroups is checked before any key or password"
text: "Step through Bob and then Alice connecting after AllowGroups ssh-users."
simplifies: "The host-key check and key exchange are left out; both connections have done them before these steps. In Task 3 Bob connects from srv1 itself; the card draws him on his own."
stage:
  nodes:
    bob: {at: [60, 50], icon: "🧑", label: "bob"}
    alice: {at: [60, 250], icon: "🧑", label: "alice"}
    sshd: {at: [380, 150], kind: server, label: "srv1 · sshd"}
  links:
    - bob-sshd
    - alice-sshd
tables:
  "sshd's decisions":
    columns: [user, "in ssh-users?", result]
    rows: []
simulate:
  - caption: "Bob's client names the user bob. sshd looks up bob's groups: none of them is ssh-users."
    send: [{from: bob, to: sshd, label: "user bob", color: "#1c7ed6"}]
    tables: {"sshd's decisions": {set: [[bob, "no", ""]]}}
  - caption: "sshd marks bob as not allowed and logs why. It still answers him like anyone else, Permission denied, but no key or password of his can succeed."
    send: [{from: sshd, to: bob, label: "Permission denied", color: "#c92a2a"}]
    tables: {"sshd's decisions": {set: [[bob, "no", "refused, logged"]]}}
    ports: {sshd:bob: {text: "not allowed", tone: bad}}
  - caption: "Alice's client names alice. She is in ssh-users, so publickey authentication goes ahead as in lab 1, and her key lets her in."
    send: [{from: alice, to: sshd, label: "user alice + key", color: "#1c7ed6"}, {from: sshd, to: alice, label: "accepted", color: "#2b8a3e", at: 0.7}]
    tables: {"sshd's decisions": {set: [[alice, "yes", "key checked, in"]]}}
    ports: {sshd:alice: {text: "allowed", tone: ok}}
  - caption: "The result: only members of ssh-users can log in. Bob was turned away before his key was even looked at, and only srv1's log says why."
```

**Predict.** After `AllowGroups ssh-users`, Bob tries to log in. What will his own screen tell him, and where would you look to learn why he was refused?

**Task 3.** On `srv1`, make the group `ssh-users`, put Alice in it, add `AllowGroups ssh-users` to your drop-in, test and reload. Then have Bob try from `srv1` itself, to its own address `127.0.0.1`, and read the log.

```bash on:srv1
groupadd ssh-users
usermod -aG ssh-users alice
echo 'AllowGroups ssh-users' >> /etc/ssh/sshd_config.d/00-hardening.conf
sshd -t && systemctl reload ssh
sshd -T | grep allowgroups
ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new bob@127.0.0.1 true
journalctl -u ssh --no-pager | grep bob | tail -n 2
```

| Command | Meaning |
|---|---|
| `groupadd ssh-users` | make the group |
| `usermod -aG ssh-users alice` | add (`-a`) the group to Alice's other groups (`-G`); without `-a`, `-G` replaces them |
| `echo '…' >> …/00-hardening.conf` | append the line to your drop-in |
| `sshd -T \| grep allowgroups` | confirm `sshd` reads the new rule |
| `ssh … -o StrictHostKeyChecking=accept-new bob@127.0.0.1 true` | log in as Bob; `accept-new` saves the unknown host key without asking (lab 1) |
| `journalctl -u ssh --no-pager \| grep bob \| tail -n 2` | the last two log lines about Bob |

Check from `ws1` that Alice still gets in:

```bash on:ws1
su - alice -c 'ssh alice@srv1 id'
```

### What happened

```text
allowgroups ssh-users
Warning: Permanently added '127.0.0.1' (ED25519) to the list of known hosts.
bob@127.0.0.1: Permission denied (publickey).
Dec 16 05:09:29 srv1 sshd-session[845]: User bob from 127.0.0.1 not allowed because none of user's groups are listed in AllowGroups
Dec 16 05:09:29 srv1 sshd-session[845]: Connection closed by invalid user bob 127.0.0.1 port 48760 [preauth]
```

On `ws1`:

```text
Enter passphrase for key '/home/alice/.ssh/id_ed25519':
uid=1000(alice) gid=1000(alice) groups=1000(alice),1002(ssh-users)
```

Two views of the same refusal:

- **Bob's client** only saw the usual `Permission denied (publickey)`. `sshd` doesn't tell a stranger which accounts exist or why.
- **The log** has the reason. `sshd` refused Bob as soon as he named himself (`not allowed because none of user's groups are listed in AllowGroups`). It then treated him as an invalid user. When Bob's client gave up, the log recorded the connection as closed by him: in OpenSSH's source, "Connection closed by" is what the server logs when the other end closes the connection ([packet.c](https://github.com/openssh/openssh-portable/blob/V_10_0_P1/packet.c)). `[preauth]` marks that this happened before authentication.

The vague answer is deliberate, and so is its shape. The standard suggests that when an account doesn't exist, the server can go on offering the usual methods and never accept any, so that it doesn't reveal which accounts exist ([RFC 4252 §5](https://www.rfc-editor.org/rfc/rfc4252.html#section-5)). OpenSSH does the same for a user it won't allow. The conversation goes on, and every attempt fails ([Provos, Friedl and Honeyman, 2003, §4.1](https://www.usenix.org/legacy/event/sec03/tech/full_papers/provos_et_al/provos_et_al_html/index.html)).

The price is paid by honest users such as Bob, who can't tell a wrong key from a missing group. That is why the first question to an administrator should be what the log says.

<details class="deeper"><summary>Going deeper: why the log names sshd-session, and what preauth marks</summary>

The server needs root's powers for a few things: reading the host key, checking a login, and becoming the user who logged in. Early versions did everything with those powers, including reading data from strangers. One programming mistake in that code could then give a stranger control of the machine.

In 2003 Niels Provos, Markus Friedl and Peter Honeyman described the cure they had built into OpenSSH, **privilege separation**. A process without powers talks to the network. When it needs something privileged, it asks a small process that has the powers, called the monitor, which answers only the few requests that make sense at that moment. It doesn't hand over the host key, for example. It signs, and returns the signature. By their count, about two thirds of the source code then ran without special powers ([Provos, Friedl and Honeyman, 2003](https://www.usenix.org/legacy/event/sec03/tech/full_papers/provos_et_al/provos_et_al_html/index.html)).

The label in Bob's log line marks the time before login, when the server is dealing with somebody unknown.

OpenSSH has kept splitting. Version 9.8 moved each connection into a program of its own, the one named in your log, so that the listener no longer needs to speak SSH at all ([release notes](https://www.openssh.com/txt/release-9.8)). Version 10.0, which this lab runs, moved the login step into yet another, so that the code strangers can reach shares no memory with the rest ([release notes](https://www.openssh.com/txt/release-10.0)). None of it replaces updates: 9.8 also fixed a critical flaw that could let an attacker run code with root's privileges.

</details>

On `ws1`, `id` ran in Alice's new session on `srv1`. It printed her user ID (`uid`), her main group (`gid`) and her groups. They now include `1002(ssh-users)`, because she logged in after `usermod`. Her key still works, so she passes both tests: she is in the group, and she has the key.

```quiz
question: "A new employee, Carol, gets an account on srv1 and a key in her authorized_keys, but no one adds her to ssh-users. What happens when she tries to log in?"
choices:
  - text: "sshd refuses her before looking at her key, and logs that none of her groups is allowed"
    correct: true
    why: "AllowGroups is checked when the user is named, before any method; the key is never considered."
  - text: "She gets in, because she has a valid key"
    why: "A key proves who she is, but AllowGroups decides whether that person may log in at all."
  - text: "She gets in once, and AllowGroups applies from the next login"
    why: "AllowGroups applies to every new connection after the reload."
```

## Summary

- sshd reads the drop-in files before the rest of its main file, and for most settings the first value it reads wins.
- Reading the files by eye can mislead you; sshd's extended test mode prints the settings it works out from all of them.
- You saw your own rules lose to a vendor's file with a lower number, then win once your file was read first.
- Two methods can ask for a password, so both have to be off. A login is only as strong as the weakest method allowed.
- Test the files, keep one session open, and try a new login before you close it.
- A reload changes the rules for new connections and leaves open sessions alone. You saw the server stop offering passwords after it.
- A key answers who you are, and the allow list answers whether you should be logging in here. A login has to pass both.
- The client gets the same vague refusal every time; the reason is in the server's log.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Drop-in | A small file in a settings folder that adds or changes a few settings | Where sshd reads its settings |
| First value wins | For most settings sshd uses the first value it reads and ignores later ones | The first value wins |
| Syntax test | Reads every file and reports errors, nothing else | Seeing what sshd will really do |
| Extended test mode | Prints every setting with the value sshd will use | Seeing what sshd will really do |
| Keyboard-interactive | A login method in which the server asks questions, often a password | The rules this lab changes |
| Reload | sshd starts itself again and reads its files; open sessions keep their settings | How a reload works |
| SIGHUP | The hangup signal, which tells sshd to read its files again | How a reload works |
| Allow list | Only the groups you name may log in; everyone else is refused | Part 3 |
| Privilege separation | A process without powers talks to the network and asks a small one that has them | Part 3 |

## Verify

```console
labctl check hardening-ssh-server
```

The **Checks** panel runs the same checks.

## Security lens

- An attacker who can reach port 22 tries passwords against every account all day. With password methods off, there is nothing to guess. `journalctl -u ssh | grep -c 'Failed password'` counts (`-c`) the attempts on a server that still allows them.
- A drop-in with a low number (`00-…`) silently overrides yours. After any package upgrade or install, `sshd -T` tells the truth about the running rules; reading one file does not.
- Notice a change: compare `sshd -T` output with a saved copy, and watch `/etc/ssh/sshd_config.d` for new files.
- Stop root logins (`PermitRootLogin no`) so every action has a name behind it, and keep an allow list so a new account can't log in until someone decides it should.

## Further consideration

1. OpenSSH's `PermitRootLogin` default is `prohibit-password`, not `no`. When might a root login with a key still be the right tool, and what would you add to limit it?
2. Passwords are off, so a lost key locks a person out. How would you let Alice back in without turning passwords on for everyone?

## Reference

- [sshd_config(5)](https://man.openbsd.org/sshd_config.5): `Include`, "the first obtained value will be used", `PasswordAuthentication`, `KbdInteractiveAuthentication`, `PermitRootLogin`, `AllowGroups` and the order of the allow and deny checks (Concepts, Parts 1, 3)
- [sshd(8)](https://man.openbsd.org/sshd.8): `-t`, `-T`, `-D`, and SIGHUP making sshd re-execute and read its configuration (Concepts, Part 2)
- [ssh_config(5)](https://man.openbsd.org/ssh_config.5): `BatchMode`, `PubkeyAuthentication`, `StrictHostKeyChecking` (Parts 2, 3)
- [sshd_config(5) in Debian 13](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html): the page for the lab's OpenSSH 10.0; Debian's own `Include` line, `KbdInteractiveAuthentication no` and `Subsystem sftp` were read from `/etc/ssh/sshd_config` in the lab (Concepts, Part 1)
- [systemd.service(5)](https://man7.org/linux/man-pages/man5/systemd.service.5.html): `ExecStartPre`, `ExecStart`, `ExecReload` (Part 2)
- [journalctl(1)](https://man7.org/linux/man-pages/man1/journalctl.1.html): `-u` and `--no-pager` (Parts 2, 3)
- [usermod(8)](https://man7.org/linux/man-pages/man8/usermod.8.html): `-a` and `-G` (Part 3)
- [RFC 4252 §5 and §8](https://www.rfc-editor.org/rfc/rfc4252.html#section-5): the authentication request and the "methods that can continue" list in a failure (Part 2)
- [OpenSSH 10.0 packet.c](https://github.com/openssh/openssh-portable/blob/V_10_0_P1/packet.c), source: the "Connection closed by" log line is written when the other end closes the connection (Part 3)
- [RFC 4252 §4 and §5](https://www.rfc-editor.org/rfc/rfc4252.html#section-4): the server leads the login, and doesn't have to reveal which accounts exist (Parts 2, 3)
- [RFC 4251 §9.4](https://www.rfc-editor.org/rfc/rfc4251.html#section-9.4): only as strong as the weakest method, and checking both identity and policy (Concepts, Part 3)
- [RFC 4256 §2](https://www.rfc-editor.org/rfc/rfc4256.html#section-2): why keyboard-interactive exists (Concepts)
- [SSH: Secure Login Connections over the Internet](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/index.html), Tatu Ylönen, 6th USENIX Security Symposium, 1996, §5.2: why the server lists the methods that can continue (Part 2)
- [Preventing Privilege Escalation](https://www.usenix.org/legacy/event/sec03/tech/full_papers/provos_et_al/provos_et_al_html/index.html), Niels Provos, Markus Friedl and Peter Honeyman, 12th USENIX Security Symposium, 2003: privilege separation, and how a refused user is handled (Part 3)
- [ssh_config(5) in Debian 13](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html): what the first-value rule means for the order of settings (Concepts)
- OpenSSH release notes: [7.0](https://www.openssh.com/txt/release-7.0) the root login default (Introduction), [8.2](https://www.openssh.com/txt/release-8.2) included files, [9.8](https://www.openssh.com/txt/release-9.8) penalties, the split server and a security fix, [10.0](https://www.openssh.com/txt/release-10.0) the separate login program (Concepts, Parts 2, 3)
