# Fixing findings by hand, and proving each fix

## Introduction

**What this lab is about.** Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about, and lab `baseline-scan-first-scan` found 150 failed rules on `srv1`. This lab fixes the first few by hand, starting with the remote-login service, Secure Shell (SSH), because that is where someone on the network would start. Each fix is proved with a rescan of just that rule, and on the way you meet a case where the SSH server and the scanner disagree about the same file.

**Where SSH and OpenSSH came from.** Tatu Ylönen, at Helsinki University of Technology in Finland, designed the first version of SSH in 1995, prompted by a password-sniffing attack on his university's network. Its goal was to replace rlogin, Telnet, the File Transfer Protocol (FTP) and rsh, which offered neither strong authentication nor confidentiality ([Wikipedia, SSH](https://en.wikipedia.org/wiki/SSH), citing Ylönen). He tells the sniffer story himself ([Ylönen, "The new skeleton key", 2013](https://web.archive.org/web/20170820162632/https://www.scmagazineuk.com/the-new-skeleton-key-changing-the-locks-in-your-network-environment/article/545848/)). SSH was first published on the Internet in July 1995, and his 1996 paper calls it a replacement for rsh, rlogin, rcp, rdist and telnet ([Ylönen, 1996](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.html)).

OpenSSH, the SSH server on `srv1`, came four years later, and the project's own history page tells the story. In 1999, OpenBSD developers set out to free the SSH code and clean up its licenses. OpenSSH is derived from the last free release of the original program by Ylönen, version 1.2.12; later versions of his program carried more restrictive licenses. The OpenBSD team forked from Björn Grönvall's bug-fixed copy of that release.

The initial import was on 26 September 1999, about two months before the OpenBSD 2.6 release that first shipped it. Among the first contributors were Theo de Raadt, Niels Provos, Markus Friedl, Bob Beck and Aaron Campbell ([OpenSSH, Project History](https://www.openssh.com/history.html)).

**Where this lab fits.** This is the third lab of the scan series in the module "Hardening to a baseline in practice", after `baseline-scan-first-scan` and `baseline-scan-read-findings`. The next lab, `baseline-scan-remediate`, lets the scanner write the fixes instead, for the findings that are too many to fix by hand.

## Before you start

- `baseline-scan-first-scan`: the first full scan, `stig-1.xml` in `/srv/scans` on `srv1`, and how to read a rule's result.
- Editing a file in a terminal, and starting, stopping and reloading a service with systemd. Each command is explained where it is used.
- Helpful: `baseline-primer`, the part on Open Vulnerability and Assessment Language (OVAL) checks and their `check="all"` test. This lab explains the piece it needs.

## Scenario

The first scan of `srv1` failed 150 rules. You start where an attacker on the network would start: the Secure Shell (SSH) service. In this lab you fix seven of those findings yourself, one at a time, and prove each one with a rescan of just that rule:

| Problem on `srv1` | Rule that finds it | Part |
|---|---|---|
| root can log in over SSH | `sshd_disable_root_login` | 1 |
| the SSH service isn't set to start at boot | `service_sshd_enabled` | 1 |
| nobody is warned before a local login | `banner_etc_issue` | 2 |
| nobody is warned before an SSH login | `sshd_enable_warning_banner` | 2 |
| SSH never drops a silent connection | `sshd_set_idle_timeout`, `sshd_set_keepalive` | 3 |
| an idle shell stays open forever | `accounts_tmout` | 3 |

On the way you meet a case where `sshd` and the scanner disagree, and learn why the scanner is right to be stricter.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10, systemd) | the server to harden; the scanner runs here | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (AlmaLinux 10, systemd) | the administrators' workstation | `eth1` `192.168.1.20/24` |

### What's real here, and what's a stand-in

Everything you change in this lab is real. `sshd` on `srv1` is the real OpenSSH server, and `ws1` logs in to it over the lab network with a key made for this lab. The files you edit, and the scanner's verdicts on them, are what a real server would show.

Three things differ from a real server, and each one shows up in a Part:

- **"At boot" means "when the container starts".** `srv1` is a container on the lab's virtual machine (VM), so it never boots a kernel of its own. Its first process is systemd, though, as on a real server (the **Tests** panel's "Is systemd running on srv1?" asks it). When the container starts, systemd starts every enabled service, just as it would at boot. As installed, `sshd` is not enabled; the lab's own start-up script starts it for you each time, so you can reach `srv1` before you fix that.
- **There is no console login to watch.** A terminal on `srv1` opens a shell directly, without a login prompt, so you won't see the local login notice there. You see the SSH one from `ws1`.
- **`rule-result` was made for this lab.** It is a short script on `srv1`, not part of OpenSCAP. It calls `oscap` exactly as you could, and `cat /usr/local/bin/rule-result` shows how.

## Concepts for this lab

### Fix, then prove

A fix you haven't measured is a guess. Every fix in this lab follows the same loop:

1. read what the rule wants;
2. change one thing;
3. check that the service still works;
4. rescan that rule.

Scanning one rule takes about a second; the whole profile takes about 12 seconds on the lab machine. The helper `rule-result` does the one-rule scan. It runs `oscap xccdf eval --profile stig --rule RULE` for each rule you name, and prints one line per rule: the rule's short name and its result.

```bash on:srv1
rule-result sshd_disable_root_login service_sshd_enabled
```

Once every rule you meant to fix passes, a full rescan is the record. It is what you compare next month's scan with, and it shows you didn't break another rule on the way.

### Where sshd reads a setting

The SSH server, `sshd`, reads `/etc/ssh/sshd_config`. Near its top, that file has this line:

```text
Include /etc/ssh/sshd_config.d/*.conf
```

So every `.conf` file in that folder, called a **drop-in**, is read at that point, in name order. For most keywords, the manual page `sshd_config(5)` says "the first obtained value will be used". Put together:

- a drop-in called `25-…` beats one called `50-…`, because it is read first;
- both beat a line further down in `sshd_config` itself.

It's like a stack of notes where only the first note to mention a topic counts. Package maintainers rely on this to ship defaults; you need it to know which file to change.

The manual page says the included file names are expanded and processed in lexical order. So a setting's place in the stack depends on a file's name as well as on its line. In practice that lets a vendor, a package and you each keep a file of your own. The cost is that no single file shows the whole truth any more, which is what the extended test mode below is for.

<details class="deeper"><summary>Going deeper: how young the drop-in folder is</summary>

OpenSSH **8.2, released on 14 February 2020,** brought the Include keyword, which pulls in the drop-in folder, to the server's configuration ([OpenSSH release notes, 8.2](https://www.openssh.com/releasenotes.html)). The folder is younger than you might think.

</details>

Two test modes of `sshd` help:

- `sshd -T` (extended test mode) reads all the files and prints the value of every keyword that `sshd` would use. It is always the first thing to look at.
- `sshd -t` (test mode) checks the files for errors without printing. Run it before every reload, because a broken file stops `sshd` from starting again.

### The scanner looks at files, not at sshd

The scanner doesn't ask `sshd`. It reads the files. Its check for root logins is written in OVAL, the language the scanner's content uses for the machine's side of a rule. It collects every `PermitRootLogin` line from `sshd_config` and from the drop-in folder, and requires **all** of them to say `no` (lesson `baseline-primer`, the `check="all"` part).

That is stricter than `sshd`, which uses only the first. The strictness is deliberate: a later file saying `yes` is a trap for the next person who renames a file. So a finding that is fixed for `sshd` but still fails in the scan almost always means a second file says something else.

## Part 1 — Root logins and the SSH service

### Why

Logging in as root over the network means everyone who knows root's password, or holds a root key, looks the same in the logs. The Security Technical Implementation Guide (STIG) wants people to log in as themselves and then become root, so that every action has a name.

The rule's own rationale in the content says the same in two parts. Even over an encrypted channel, refusing direct root logins adds a layer of security; and a login with a personal account gives individual accountability and cuts down direct attacks on root's password ([ComplianceAsCode, sshd_disable_root_login](https://github.com/ComplianceAsCode/content/blob/v0.1.82/linux_os/guide/services/ssh/ssh_server/sshd_disable_root_login/rule.yml)).

OpenSSH itself moved part of the way on its own. Until version 7.0, the server's default was to let root log in. That release changed the default from yes to prohibit-password, which refuses passwords and keyboard-interactive logins for root but still accepts a key ([OpenSSH release notes, 7.0](https://www.openssh.com/releasenotes.html)). The STIG asks for the last step, no, so that root can't log in over SSH at all. A drop-in that sets yes, like the one this server ships with, undoes both.

<details class="deeper"><summary>Going deeper: when the root-login default changed</summary>

OpenSSH **7.0, released on 11 August 2015,** changed the default for root logins ([OpenSSH release notes, 7.0](https://www.openssh.com/releasenotes.html)).

</details>

The service rule is about the other half. A hardened `sshd` is no use if, after the next reboot, the server can't be reached at all, or is reached by some other, unhardened, service.

### How

Find the files that set the option, and the value `sshd` uses:

```bash on:srv1
grep -ri permitrootlogin /etc/ssh/sshd_config /etc/ssh/sshd_config.d/
sshd -T | grep permitrootlogin
systemctl is-enabled sshd
```

| Command | What it does |
|---|---|
| `grep -ri permitrootlogin FILE DIR` | search the main file and every file in the drop-in folder (`-r`, recursive), ignoring upper and lower case (`-i`) |
| `sshd -T \| grep permitrootlogin` | the value `sshd` would actually use; `-T` prints keywords in lower case |
| `systemctl is-enabled sshd` | whether systemd starts `sshd` at boot: `enabled` or `disabled` |

```text
/etc/ssh/sshd_config:#PermitRootLogin prohibit-password
/etc/ssh/sshd_config:# the setting of "PermitRootLogin prohibit-password".
/etc/ssh/sshd_config.d/25-permitrootlogin.conf:PermitRootLogin yes
permitrootlogin yes
disabled
```

Read it line by line:

- The two lines from `sshd_config` start with `#`, so they are comments: `sshd` ignores them.
- The `yes` comes from a drop-in the image ships, `25-permitrootlogin.conf`.
- `sshd -T` confirms that `yes` is the value in use.
- `disabled`: `sshd` is running now only because the lab started it, and wouldn't start on its own.

**Predict.** If you add `/etc/ssh/sshd_config.d/00-site.conf` with `PermitRootLogin no`, what does `sshd -T` say, and what does the scan say?

**Task 1.** Make `sshd` refuse root logins in a way the scan accepts, and make `sshd` start at boot. Prove both rules with `rule-result`:

```bash on:srv1
nano /etc/ssh/sshd_config.d/25-permitrootlogin.conf
sshd -t && systemctl reload sshd
systemctl enable sshd
rule-result sshd_disable_root_login service_sshd_enabled
```

| Line | What it does |
|---|---|
| `nano FILE` | opens the file in a simple editor; save with Ctrl-O, leave with Ctrl-X |
| `sshd -t && systemctl reload sshd` | test the files; only if the test passes (`&&`), tell `sshd` to read its configuration again |
| `systemctl enable sshd` | makes systemd start `sshd` at boot (here: whenever `srv1` starts) |
| `rule-result RULE RULE` | rescans just those two rules |

### What happened

If you tried the `00-site.conf` shortcut first, this is what was measured on the lab:

```text
permitrootlogin no
sshd_disable_root_login fail
```

`sshd` uses `no`, because `00-site.conf` sorts first and its value is read first. The scanner still fails the rule, because `25-permitrootlogin.conf` still says `yes`. The card shows both readers side by side.

```show
title: "Which PermitRootLogin wins?"
text: "Step through how sshd and the scanner each read the same files."
simplifies: "Only the files that mention PermitRootLogin are shown; sshd reads every drop-in. The 00-site.conf shortcut is the Predict's. The line systemctl enable prints, Created symlink …, is left out."
scene:
  - type: tree
    from: "baseline-scan-fix-by-hand, OpenSSH and OpenSCAP 1.4.6 on srv1"
    nodes:
      - {id: etc_ssh, label: "/etc/ssh/"}
      - {id: main, parent: etc_ssh, label: "sshd_config"}
      - {id: dropins, parent: etc_ssh, label: "sshd_config.d/"}
      - {id: d00, parent: dropins, label: "00-site.conf", hidden: true}
      - {id: d25, parent: dropins, label: "25-permitrootlogin.conf"}
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "baseline-scan-fix-by-hand, OpenSSH and OpenSCAP 1.4.6 on srv1"}
simulate:
  - caption: "sshd_config only has the option in comments. The yes comes from a drop-in the image ships."
    run:
      cmd: "grep -ri permitrootlogin /etc/ssh/sshd_config /etc/ssh/sshd_config.d/"
      out: |
        /etc/ssh/sshd_config:#PermitRootLogin prohibit-password
        /etc/ssh/sshd_config:# the setting of "PermitRootLogin prohibit-password".
        /etc/ssh/sshd_config.d/25-permitrootlogin.conf:PermitRootLogin yes
      hl: {"25-permitrootlogin.conf:PermitRootLogin yes": bad}
    mark: {main: {text: "comments only", tone: muted}, d25: {text: "yes", tone: bad}}
  - caption: "sshd -T prints the value sshd really uses: yes."
    run:
      cmd: "sshd -T | grep permitrootlogin"
      out: permitrootlogin yes
      hl: {permitrootlogin yes: bad}
  - caption: "A tempting shortcut: a new drop-in that sorts first, 00-site.conf, saying no. sshd reads drop-ins in name order and keeps the first value, so it now says no. The scanner needs every line to say no, and 25-… still says yes: fail."
    add: [d00]
    run:
      cmd: "sshd -T | grep permitrootlogin; rule-result sshd_disable_root_login"
      out: |
        permitrootlogin no
        sshd_disable_root_login fail
      hl: {permitrootlogin no: ok, sshd_disable_root_login fail: bad}
    mark: {d00: {text: "no (read first)", tone: ok}, d25: {text: "yes (ignored by sshd)", tone: bad}}
  - caption: "The fix that satisfies both: change the yes to no where it is written, and enable sshd at boot. Now no file says yes, and both rules pass."
    run:
      cmd: "rule-result sshd_disable_root_login service_sshd_enabled"
      out: |
        service_sshd_enabled pass
        sshd_disable_root_login pass
      hl: {service_sshd_enabled pass: ok, sshd_disable_root_login pass: ok}
    mark: {d25: {text: "no", tone: ok}}
```

With the `yes` changed to `no` where it is written, and the service enabled:

```text
Created symlink '/etc/systemd/system/multi-user.target.wants/sshd.service' → '/usr/lib/systemd/system/sshd.service'.
service_sshd_enabled pass
sshd_disable_root_login pass
```

The first line is `systemctl enable` at work. Enabling a service means a link in the folder of things systemd starts for normal multi-user operation (`multi-user.target.wants`). The next two lines are `rule-result`: both rules now pass.

From `ws1`, `ssh root@srv1 true` is now refused (`Permission denied (publickey,…)`), while `ssh alice@srv1` works. The image's package left that drop-in in place on purpose. In a real fleet, the same file comes back with the next package update or image build, which is exactly what a scheduled rescan catches (lab `baseline-scan-drift`).

```quiz
question: "sshd -T says permitrootlogin no, but sshd_disable_root_login still fails. What do you look for?"
choices:
  - text: "Another file under /etc/ssh that still sets PermitRootLogin to something else"
    correct: true
    why: "The check needs every PermitRootLogin line to say no; sshd uses only the first one it reads."
  - text: "A scanner bug: sshd is the authority"
    why: "The scanner is stricter by design; a file that says yes is a trap even when another file wins today."
  - text: "Whether sshd was reloaded"
    why: "Reload matters for sshd, but the scanner reads the files, so reload doesn't change its result."
```

## Part 2 — The login notice

### Why

A login notice is a legal measure, not a technical one. It tells everyone, before they log in, that the system is monitored and who may use it. The STIG profile requires the exact text of the US Department of Defense (DoD) notice. An organization outside the DoD would set its own text with a tailored value. The scanner compares the whole text, so a paraphrase fails.

The control behind the rule is AC-8, system use notification, in Special Publication (SP) 800-53 of the National Institute of Standards and Technology (NIST). For a US government system it says what the notice must state before access is granted:

- users are accessing a US government system;
- use may be monitored, recorded and audited;
- unauthorized use is prohibited and subject to criminal and civil penalties;
- using the system means consent to monitoring.

Its guidance adds that the notice is only for logins by people, and that the organization's general counsel should review its wording ([NIST SP 800-53 Rev. 5, AC-8](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)). That is why the text is fixed and why lawyers, not engineers, own it.

The timing matters too. The sshd_config(5) manual page says the Banner file is sent to the remote user before authentication is allowed. Someone who never gets a password right has still been shown the notice.

### How

Two rules check two places:

- `banner_etc_issue` checks the text of `/etc/issue`, which is shown before a local login.
- `sshd_enable_warning_banner` checks that `sshd` sends a file before an SSH login. The keyword is `Banner`, followed by the file's path.

The required text is in `/root/dod-notice.txt` on `srv1`, copied from the profile's value. Put your own SSH settings in one drop-in of your own, `10-stig.conf`. It sorts before the vendor's files, so its values win, and you always know where to look.

First look at both places as they are:

```bash on:srv1
cat /etc/issue
sshd -T | grep banner
```

`cat` prints the file; `sshd -T | grep banner` shows which file, if any, `sshd` sends before login.

```show
title: "Two places, one notice"
text: "Step through where the notice is shown, and which rule checks each place."
simplifies: "A graphical login screen has a third rule of its own; srv1 has none."
stage:
  nodes:
    notice: {at: [250, 40], icon: "📜", label: "DoD notice text"}
    issue: {at: [80, 160], icon: "📄", label: "/etc/issue"}
    sshd: {at: [420, 160], icon: "⚙", label: "sshd Banner"}
    console: {at: [80, 270], icon: "🖥", label: "console login"}
    ws1: {at: [420, 270], icon: "⌨", label: "ws1 (SSH)"}
  links:
    - notice-issue
    - issue-sshd
    - issue-console
    - sshd-ws1
simulate:
  - caption: "The notice's text goes into /etc/issue, word for word: banner_etc_issue checks it."
    send: [{from: notice, to: issue, label: "copy", color: "#1c7ed6"}]
  - caption: "A local login prints /etc/issue before the prompt."
    send: [{from: issue, to: console, label: "shown", color: "#2b8a3e"}]
  - caption: "Banner /etc/issue makes sshd send the same file before authentication: sshd_enable_warning_banner checks it. One file now feeds both places, so both rules pass and every login shows the same notice."
    send: [{from: issue, to: sshd, label: "Banner", color: "#1c7ed6"}, {from: sshd, to: ws1, label: "shown", color: "#2b8a3e", at: 0.6}]
```

**Task 2.** Put the DoD notice in `/etc/issue` and make `sshd` show it before every SSH login. Prove both rules with `rule-result`, and log in from `ws1` to see it:

```bash on:srv1
cp /root/dod-notice.txt /etc/issue
nano /etc/ssh/sshd_config.d/10-stig.conf
sshd -t && systemctl reload sshd
rule-result banner_etc_issue sshd_enable_warning_banner
```

```bash on:ws1
ssh alice@srv1 true
```

On `srv1`: `cp` copies the notice over `/etc/issue`. In `nano`, write the `Banner` line into your new drop-in. Then test, reload and rescan as in Part 1. On `ws1`, `ssh alice@srv1 true` logs in as alice, runs the command `true` (which does nothing) and logs out, so you see only what comes before.

### What happened

Before, `/etc/issue` held the distribution's two lines, `\S` and `Kernel \r on \m`. Those are escape codes that the console's login program fills in with the system's name, the kernel release and the machine type. `sshd -T` said `banner none`: no notice at all.

A short notice of your own, such as `Authorized users only.`, fails `banner_etc_issue`, because the rule compares the whole text. With the DoD text and `Banner /etc/issue` in `10-stig.conf`, both rules pass, and `ssh alice@srv1` from `ws1` prints the notice before it logs in:

```text
You are accessing a U.S. Government (USG) Information System (IS) that is
provided for USG-authorized use only. By using this IS (which includes any
device attached to this IS), you consent to the following conditions:
```

```quiz
question: "Your company isn't part of the DoD, and legal has written its own notice. What should happen to banner_etc_issue?"
choices:
  - text: "Tailor the profile so the rule's banner value is your text, and keep the rule"
    correct: true
    why: "The requirement (show a notice) still applies; only the value changes, and tailoring records that."
  - text: "Use the DoD text anyway so the scan passes"
    why: "A notice is a legal statement; the wrong one helps nobody, even if the scan is green."
  - text: "Delete the rule from the profile"
    why: "Deselecting drops the requirement; changing a value is the smaller, honest change."
```

## Part 3 — Idle sessions

### Why

An open terminal nobody is watching is an open door. Two layers end idle sessions:

- `sshd` can probe a silent client and drop the connection;
- the shell itself can log out after a while with no input, which also covers a console login.

The STIG profile sets both to 10 minutes. The profile's values are `sshd_idle_timeout_value` 600 seconds, `var_sshd_set_keepalive` 1 and `var_accounts_tmout` 600 seconds.

The content gives much the same reason for the SSH rule and the shell rule: ending an idle session within a short time reduces the window in which someone else can take over a session that was left unattended ([ComplianceAsCode, sshd_set_idle_timeout](https://github.com/ComplianceAsCode/content/blob/v0.1.82/linux_os/guide/services/ssh/ssh_server/sshd_set_idle_timeout/rule.yml)). The trade-off is plain: ten minutes protects a forgotten terminal, and annoys the administrator who stepped away to read a manual.

Why does sshd probe the client itself, when the operating system already has Transmission Control Protocol (TCP) keepalives? The manual page answers it directly. The server's client-alive messages travel inside the encrypted channel, so they can't be spoofed, while a TCP keepalive can be. Each probe waits for a reply, and the count says how many unanswered probes sshd accepts before it disconnects; with a count of 1, the first unanswered probe ends the session ([sshd_config(5)](https://man7.org/linux/man-pages/man5/sshd_config.5.html)).

### How

**For `sshd`**, two keywords work together:

- `ClientAliveInterval 600`: after 600 seconds with nothing from the client, send it a probe;
- `ClientAliveCountMax 1`: drop the connection after one unanswered probe.

**For the shell**, Bash logs out when `TMOUT` seconds pass at the prompt with no input. The rule also wants the variable read-only and exported, so a user can't just unset it. Its OVAL check looks for one exact form, a line matching this pattern in `/etc/profile` or in a `.sh` file in `/etc/profile.d`:

```text
^[\s]*(?:typeset|declare)[\s]+-xr[\s]+TMOUT=([\w$]+).*$
```

Read the pattern left to right:

| Piece | Matches |
|---|---|
| `^[\s]*` | the start of the line, then any number of spaces or tabs |
| `(?:typeset\|declare)` | the word `typeset` or the word `declare` |
| `[\s]+-xr[\s]+` | spaces, then exactly `-xr`, then spaces |
| `TMOUT=([\w$]+)` | `TMOUT=` and a value made of letters, digits, `_` or `$` |
| `.*$` | anything else up to the end of the line |

In Bash, `declare -x` exports a variable and `declare -r` makes it read-only; `-xr` does both.

```show
title: "Two timers for one idle session"
text: "Step through how an idle SSH session ends."
simplifies: "Times are the profile's values; real clients may send keepalives of their own, which also count as traffic."
stage:
  nodes:
    ws1: {at: [60, 140], icon: "⌨", label: "ws1"}
    sshd: {at: [280, 140], icon: "⚙", label: "sshd on srv1"}
    shell: {at: [480, 140], icon: "🐚", label: "bash (TMOUT)"}
  links:
    - ws1-sshd
    - sshd-shell
simulate:
  - caption: "alice logs in and walks away. The shell waits at the prompt."
    send: [{from: ws1, to: sshd, label: "login", color: "#1c7ed6"}, {from: sshd, to: shell, label: "session", color: "#1c7ed6", at: 0.5}]
  - caption: "600 s with no input: bash ends the shell, which ends the SSH session."
    send: [{from: shell, to: sshd, label: "exit", color: "#c92a2a"}]
  - caption: "If the network went silent instead, sshd's probe after 600 s gets no answer and sshd drops the connection. Either way, an idle session doesn't stay open: the shell's timer covers a quiet user, sshd's covers a dead connection."
    send: [{from: sshd, to: ws1, label: "probe… none", color: "#c92a2a"}]
```

**Predict.** Three ways to set the shell timeout: `TMOUT=600`, `readonly TMOUT=600; export TMOUT`, and `declare -xr TMOUT=600`. Using the pattern above, which of them will the check accept?

**Task 3.** End idle SSH sessions and idle shells after 10 minutes. Add the two `sshd` keywords to `10-stig.conf`, write `/etc/profile.d/tmout.sh`, and prove all three rules:

```bash on:srv1
nano /etc/ssh/sshd_config.d/10-stig.conf
sshd -t && systemctl reload sshd && sshd -T | grep clientalive
nano /etc/profile.d/tmout.sh
rule-result sshd_set_idle_timeout sshd_set_keepalive accounts_tmout
```

The second line is the Part 1 test-and-reload, followed this time by `sshd -T | grep clientalive` to show the two values `sshd` now uses.

### What happened

`sshd -T` now says `clientaliveinterval 600` and `clientalivecountmax 1`, and the two `sshd` rules pass.

For the shell, measured on the lab:

| Line in `tmout.sh` | Effect in Bash | `accounts_tmout` |
|---|---|---|
| `TMOUT=600` | timeout set, but not exported or read-only | fail |
| `readonly TMOUT=600; export TMOUT` | the same as `declare -xr` | fail: doesn't match the pattern |
| `declare -xr TMOUT=600` | timeout, exported and read-only | pass |

The rule's description in the content says it wants `typeset -xr` or `declare -xr`. That's a common shape for a scanner: it checks one way of writing the setting, and the rule's text tells you which.

```quiz
question: "readonly TMOUT=600; export TMOUT works in bash, but accounts_tmout fails. What is the sensible response?"
choices:
  - text: "Write it in the form the rule's description gives, declare -xr TMOUT=600"
    correct: true
    why: "The effect is the same, and the scan becomes evidence; nothing is gained by arguing with the pattern."
  - text: "Record a deviation: the setting works"
    why: "Deviations are for rules that can't or shouldn't apply. Here the fix is one line."
  - text: "Set TMOUT in root's .bashrc instead"
    why: "That covers only root, and the check reads /etc/profile and /etc/profile.d."
```

## Part 4 — The full rescan

### Why

Each fix was proven alone. The full rescan proves them together, shows nothing else broke, and gives you the second point of a trend line: `stig-1` before, `stig-2` after.

### How

The same command as the first scan, with the next number:

```bash on:srv1
cd /srv/scans
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig \
  --results stig-2.xml --report stig-2.html /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml > /dev/null
for f in stig-1.xml stig-2.xml; do echo $f; grep -o '<result>[a-z]*</result>' $f | sort | uniq -c; done
```

The scan writes `stig-2.xml` and `stig-2.html`; `> /dev/null` throws away the per-rule list it prints. The `for` loop runs the first lab's count once for each file, printing the file's name first, so the two sets of counts appear one above the other.

**Predict.** The first scan had 130 passes and 150 failures. If your seven fixes worked and nothing else changed, what should the second scan's counts be?

**Task 4.** Run a full rescan into `/srv/scans/stig-2.xml` and `stig-2.html`, and check that all seven rules you fixed pass in it.

### What happened

Measured on the lab, the rescan took about 12 seconds:

```text
stig-1.xml
    150 <result>fail</result>
    130 <result>pass</result>
stig-2.xml
    143 <result>fail</result>
    137 <result>pass</result>
```

(The output is trimmed to the two lines that changed.) Seven rules moved from fail to pass: 150 − 7 = 143, and 130 + 7 = 137. Pass and fail still add up to 280 in both scans, so no rule changed to or from another result. The not-applicable, not-checked and not-selected counts didn't change either (186, 7 and 600).

```show
title: "Before and after"
text: "Step through what changed between the two full scans."
simplifies: "Counts are from the lab machine; yours match if you fixed exactly these seven rules. notapplicable, notchecked and notselected (186, 7 and 600) didn't change and aren't shown."
scene: {type: table, from: "baseline-scan-fix-by-hand, OpenSCAP 1.4.6 on srv1: stig-1.xml vs stig-2.xml"}
tables:
  "results":
    columns: [scan, pass, fail, score]
    rows: [[stig-1, "130", "150", "43.50"]]
  "the seven rules you fixed":
    columns: [rule, Part, stig-1, stig-2]
    rows:
      - [sshd_disable_root_login, "1", fail, ""]
      - [service_sshd_enabled, "1", fail, ""]
      - [banner_etc_issue, "2", fail, ""]
      - [sshd_enable_warning_banner, "2", fail, ""]
      - [sshd_set_idle_timeout, "3", fail, ""]
      - [sshd_set_keepalive, "3", fail, ""]
      - [accounts_tmout, "3", fail, ""]
simulate:
  - caption: "The first scan: the server as installed. The seven rules you fix in Parts 1 to 3 all fail."
  - caption: "Each fix was proven alone with rule-result. The full rescan shows all seven passing together."
    tables:
      "the seven rules you fixed": {set: [[sshd_disable_root_login, "1", fail, pass], [service_sshd_enabled, "1", fail, pass], [banner_etc_issue, "2", fail, pass], [sshd_enable_warning_banner, "2", fail, pass], [sshd_set_idle_timeout, "3", fail, pass], [sshd_set_keepalive, "3", fail, pass], [accounts_tmout, "3", fail, pass]]}
  - caption: "And nothing else changed: 150 − 7 = 143 fail, 130 + 7 = 137 pass, still 280 in all. The score moves only from 43.50 to 44.97, since seven fixes are a small part of 473 rules."
    tables:
      "results": {set: [[stig-2, "137", "143", "44.97"]]}
    mark: {"results": {stig-2: {pass: ok, fail: ok}}}
```

The score went from 43.50 to 44.97. Seven fixes are a small part of 473 rules, which is why the next lab lets the scanner write the fixes.

```quiz
question: "Each rule passed with rule-result. Why still run the full rescan?"
choices:
  - text: "It is the record, it shows no other rule broke, and it can be compared with the first scan"
    correct: true
    why: "Single-rule results prove a fix; the full scan is the evidence you keep and compare."
  - text: "rule-result isn't accurate"
    why: "It runs the same scanner and check; it just reports one rule."
  - text: "The score only updates with a full scan"
    why: "True, but the score is the least useful number here; the reason is the record and the comparison."
```

## Summary

- You fixed seven findings by hand and proved each one with a rescan of just that rule, then proved them together with a full rescan: 143 failures instead of 150.
- Every fix follows the same loop: read what the rule wants, change one thing, check that the service still works, rescan.
- The SSH server uses the first value it reads, and it reads drop-in files in name order. The scanner requires every line to be right, so change the wrong value where it is written.
- Test the server's files before every reload, because a broken file stops it from starting again.
- The login notice is compared as a whole text, so a paraphrase fails. An organization with its own notice tailors the value and keeps the rule.
- Two timers end idle sessions: the SSH server's covers a dead connection, and the shell's covers a quiet user.
- A check may accept only one way of writing a setting. The rule's description says which.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Drop-in | A small extra configuration file that a service reads along with its main file | Concepts for this lab |
| First value wins | The SSH server's rule for most keywords: the first value it reads is the one it uses | Concepts for this lab |
| Extended test mode | A mode of the SSH server that prints every setting it would really use | Concepts for this lab |
| One-rule rescan | A scan of a single rule, used to prove a fix in about a second | Concepts for this lab |
| Enabled service | A service that systemd starts by itself at boot | Part 1 — Root logins and the SSH service |
| System use notification | NIST control AC-8: the notice shown before anyone logs in | Part 2 — The login notice |
| Client-alive probe | A message the SSH server sends to a silent client inside the encrypted channel | Part 3 — Idle sessions |
| Full rescan | The scan of the whole profile that you keep as the record and compare with the last one | Part 4 — The full rescan |

## Verify

```console
labctl check baseline-scan-fix-by-hand
```

The **Checks** panel runs the same checks.

## Security lens

- Disabling root logins only helps if people log in as themselves and use `sudo`: that is what puts a name on each action in the logs.
- A typo in an `sshd` drop-in stops `sshd` from starting after the next reboot or reload. `sshd -t` before every reload, and keeping a second session open while you change SSH, are cheap insurance.
- Notice it: `grep -ri permitrootlogin /etc/ssh` and `sshd -T` are the two views to compare after any package update; the rescan in lab `baseline-scan-drift` makes that automatic.
- A login notice doesn't stop anyone. It is there so that use of the system is consented to and monitoring is announced; its wording is legal's call, not yours.

## Further consideration

1. The vendor's drop-in said `PermitRootLogin yes`. Would you edit the vendor's file, delete it, or override it? What happens to each choice at the next package update?
2. A 10-minute shell timeout annoys operators who watch a long log. What would you offer them that keeps the requirement?

## Reference

- [sshd_config(5)](https://man.openbsd.org/sshd_config): `Include`, "the first obtained value will be used", `PermitRootLogin`, `Banner`, `ClientAliveInterval`, `ClientAliveCountMax` (Parts 1 to 3).
- [sshd(8)](https://man.openbsd.org/sshd): `-T` extended test mode and `-t` test mode (Parts 1 to 3).
- [sshd_config(5) on man7.org](https://man7.org/linux/man-pages/man5/sshd_config.5.html): Include files processed in lexical order; Banner sent before authentication is allowed; client-alive messages sent through the encrypted channel and not spoofable, unlike TCP keepalives (Concepts, Parts 2 and 3).
- [OpenSSH release notes](https://www.openssh.com/releasenotes.html): OpenSSH 7.0 (2015-08-11), the PermitRootLogin default changed from yes to prohibit-password; OpenSSH 8.2 (2020-02-14), the Include keyword for sshd_config (Concepts, Part 1).
- [OpenSSH, Project History](https://www.openssh.com/history.html): OpenBSD developers in 1999, Tatu Ylönen's ssh 1.2.12, Björn Grönvall's bug-fixed copy, the initial import on 26 September 1999, OpenBSD 2.6, the first team (Introduction).
- [Wikipedia, SSH](https://en.wikipedia.org/wiki/SSH), "Historical development": Ylönen at Helsinki University of Technology in 1995, the password-sniffing attack, the protocols SSH was meant to replace, citing Ylönen's own accounts (Introduction).
- T. Ylönen, ["The new skeleton key"](https://web.archive.org/web/20170820162632/https://www.scmagazineuk.com/the-new-skeleton-key-changing-the-locks-in-your-network-environment/article/545848/), a magazine opinion piece, 2 April 2013: his own account of the password sniffer attack in his university network and writing SSH (Introduction)
- T. Ylönen, ["SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.html), Sixth Security Symposium paper, 1996: first published July 1995; intended to replace rsh, rlogin, rcp, rdist and telnet (Introduction)
- [T. Ylönen, The new skeleton key: changing the locks in your network environment, SC Magazine UK (2 April 2013)](https://web.archive.org/web/20170820162632/https://www.scmagazineuk.com/the-new-skeleton-key-changing-the-locks-in-your-network-environment/article/545848/): Ylönen's own account of finding a password sniffer attack in his university network in Helsinki and writing SSH to protect data in transit; his [SSH Port](https://www.ssh.com/academy/ssh/port) story gives 1995 and the aim of replacing telnet and ftp (Introduction).
- [ComplianceAsCode, sshd_disable_root_login rule.yml](https://github.com/ComplianceAsCode/content/blob/v0.1.82/linux_os/guide/services/ssh/ssh_server/sshd_disable_root_login/rule.yml) and [sshd_set_idle_timeout rule.yml](https://github.com/ComplianceAsCode/content/blob/v0.1.82/linux_os/guide/services/ssh/ssh_server/sshd_set_idle_timeout/rule.yml), with the shell rule [accounts_tmout rule.yml](https://github.com/ComplianceAsCode/content/blob/v0.1.82/linux_os/guide/system/accounts/accounts-session/accounts_tmout/rule.yml): the rules' rationales, as in the 0.1.82 release the lab runs (Parts 1 and 3).
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), control AC-8, system use notification: what the notice must state, human logins only, legal review of the wording (Part 2).
- [agetty(8)](https://man7.org/linux/man-pages/man8/agetty.8.html): the `/etc/issue` escape codes `\S`, `\r` and `\m` (Part 2).
- [Bash Reference Manual, Bash Variables](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html): `TMOUT` (Part 3).
- [Bash Reference Manual, Bash Builtins](https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html): `declare` with `-x` (export) and `-r` (read-only) (Part 3).
- [systemctl(1)](https://man7.org/linux/man-pages/man1/systemctl.1.html): `enable`, `is-enabled` and `reload` (Part 1).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): scanning one rule with `--rule` (Concepts).
- SCAP Security Guide 0.1.82 on `srv1`: the rules' checks, the TMOUT pattern, the profile's values and the DoD notice text, read from `ssg-almalinux10-ds.xml`; every result and count above measured on the lab (Parts 1 to 4).
