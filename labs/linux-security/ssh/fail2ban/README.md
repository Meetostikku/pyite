# Banning repeated failed logins with fail2ban

## Introduction

**What fail2ban is, and the problem it solves.** A Secure Shell (SSH) server that takes keys only can't be logged in to by guessing a password. Scripts on a network still knock on its port and try, though, and each try costs the server a little work and adds lines to its log. fail2ban answers the knocking: it reads a log, notices addresses that fail again and again, and tells the firewall to refuse them for a while. It has three parts: a **filter** that recognizes a failed login in a log line, an **action** that bans and unbans an address, and a **jail** that ties a filter to its actions (jail.conf(5)).

**Where it came from.** The split into filter, action and jail grew out of a small beginning. The first release in fail2ban's changelog is dated October 12, 2004, and support for sshd came eleven days later. Reading several logs with different rules arrived in February 2005 ([changelog](https://github.com/fail2ban/fail2ban/blob/1.1.0/ChangeLog)). The project credits Cyril Jaquier as its original author ([README](https://github.com/fail2ban/fail2ban/blob/1.1.0/README.md)).

**Where this lab fits.** This is lab 3 of the series `hardening-ssh`. "Lab 1" in the text is `hardening-ssh-keys`, the lab on SSH keys, and "lab 2" is `hardening-ssh-server`, the one on the server's settings. "Lab 4", `hardening-ssh-transfer-tunnels`, comes next, with fail2ban still running on `srv1`.

## Before you start

- `hardening-ssh-server`: `srv1` takes keys only, and `journalctl -u ssh` shows what `sshd` logs.
- `users-reading-pam`: Pluggable Authentication Modules (PAM) and `pam_faillock`, which this lab compares with fail2ban.
- **Firewall basics**: a rule matches packets and accepts or rejects them, and nftables keeps its rules in chains inside tables.
- `compliance-controls-failed-logins` (optional): the same kind of test, aimed at accounts instead of addresses.

## Scenario

Since lab 2, `srv1` takes keys only, so a password guess can't succeed. Scripts on the network still knock on its SSH port all day, trying names like `admin` and `oracle`. Each try costs `srv1` a little work and adds two lines to the log, which hides the lines that matter.

In this lab you make `srv1` stop listening to an address that keeps failing:

1. Turn on fail2ban's `sshd` jail with the office's numbers.
2. Run the assessor's test from `ws1` and watch `ws1` get banned.
3. Lift the ban, and make sure the administrators' jump host is never banned.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `ws1` | Linux (Debian 13, systemd) | Alice's workstation; the assessor runs the test from here | `eth1` `192.168.1.20/24` |
| `sw1` | Linux bridge | the office switch | — |
| `srv1` | Linux (Debian 13, systemd) | the office server, where fail2ban runs | `eth1` `192.168.1.10/24` |
| `bast1` | Linux (Debian 13, systemd) | the jump host the administrators come from | `eth1` `192.168.1.30/24`, `eth2` `10.0.2.1/24` |
| `db1` | Linux (Debian 13, systemd) | the database server on the back local area network (LAN) (lab 4) | `eth1` `10.0.2.10/24` |

Work as `root` on `srv1`, `ws1` and `bast1`.

**What's real here.** fail2ban 1.1.0, `sshd`, the systemd journal and nftables are Debian 13's own. The lab image ships fail2ban switched off (`fail2ban.service` disabled), so you start it. The failed logins are the assessor's test: they ask for accounts that don't exist, so they can't succeed, and they run only inside this lab. fail2ban keeps running in lab 4. If a typo there gets `ws1` banned, lift the ban as in Task 3.

## Concepts for this lab

### What fail2ban does

fail2ban reads a log, notices addresses that fail again and again, and tells the firewall to refuse them for a while. It's like a doorman with a notebook: three wrong names from the same person within ten minutes, and that person waits outside for half an hour. Three parts make this work (jail.conf(5)):

| Part | What it is | In this lab |
|---|---|---|
| **filter** | regular expressions (`failregex`) that recognize a failed login in a log line; `<HOST>` marks where the address is | `filter.d/sshd.conf`: lines like `Invalid user admin from 192.168.1.20` |
| **action** | the commands that ban and unban an address (`actionban`, `actionunban`), and set the firewall up first (`actionstart`) | `action.d/nftables-multiport.conf` |
| **jail** | one filter, one or more actions, where to read, and the numbers | `[sshd]` |

What makes the idea travel so well, in the lesson's own reasoning, is that it asks nothing of the program it protects. If a program writes its failures to a log, a filter can read them, and the same action can do the banning.

That independence has a price. fail2ban acts on what was already logged, so it always comes a moment after the event. It also depends on the exact wording of a log line: if a program changes its message, the filter stops matching and nobody is banned. No error appears, because a filter that matches nothing looks just like a quiet day.

The **backend** says where the jail reads. `systemd` reads the systemd journal, using the filter's `journalmatch` to pick `sshd`'s entries. That matters on Debian 13: `sshd` logs to the journal, and the lab's `srv1` has no `/var/log/auth.log` file for a file-reading backend to watch.

### The three numbers

| Option | Meaning (jail.conf(5)) | Debian's `jail.conf` | The office's choice |
|---|---|---|---|
| `maxretry` | how many failures ban an address | 5 | 3 |
| `findtime` | the window, counted back from now, in which those failures must fall | `10m` | `10m` |
| `bantime` | how long the ban lasts | `10m` | `30m` |

Times are seconds, or a number with a unit: `10m` is 600 seconds, `30m` is 1800. A failure older than `findtime` no longer counts, so a slow typist who fails twice an hour is never banned.

Each number trades one mistake for another. A low failure limit stops a script sooner and catches more honest typing errors. A long window sees slow guessing, but adds up a person's mistakes over the whole day. A long ban keeps a script away longer, and does the same to a colleague. Neither the manual page nor the shipped file says why the defaults are 5 failures and 10 minutes, so treat them as a starting point rather than a recommendation.

Whatever you choose, know what the numbers can't do. The project says plainly that it can reduce the rate of wrong logins but can't remove the risk of weak authentication, and it points to two-factor or public-key logins for that ([README](https://github.com/fail2ban/fail2ban/blob/1.1.0/README.md)). On this server the keys do the protecting, and the ban keeps the noise down.

### Where the settings live

fail2ban reads its jail files in this order, and a later value replaces an earlier one (jail.conf(5)):

1. `jail.conf`
2. `jail.d/*.conf`, in alphabetical order
3. `jail.local`
4. `jail.d/*.local`, in alphabetical order

That's the opposite of `sshd`, where the first value wins (lab 2). The `.conf` files belong to the package, and an upgrade may replace them. Never edit them: put your changes in a `.local` file, which needs only the lines you change.

Two owners share these settings, and the layout keeps them apart. The package needs to improve its defaults over the years, and you need your decisions to survive that. The manual page gives this as the reason for leaving the shipped files alone: it eases upgrades ([jail.conf(5)](https://manpages.debian.org/trixie/fail2ban/jail.conf.5.en.html)). Because your file holds only your differences, it is also short enough to read as the office's policy. The cost is that no single file tells you what a jail really uses, so you ask the running service, as Part 1 does.

### How the nftables action bans

nftables is the Linux kernel's packet filter, and `nft` is its command (nft(8)). The action keeps a **set**, a named list of addresses, and one rule: a Transmission Control Protocol (TCP) packet to port 22 from an address in the set is rejected. Banning adds the address to the set and unbanning removes it, so the rule itself never changes.

The obvious alternative is one rule for each banned address, and fail2ban's older iptables action works that way: each ban inserts a rule at the top of a chain ([iptables.conf](https://github.com/fail2ban/fail2ban/blob/1.1.0/config/action.d/iptables.conf)). With a thousand addresses banned, that is a thousand rules to list and to check a packet against. A named set separates the decision from the data. The rule says what happens to a banned address, the set says who is banned, and members can come and go at any time ([nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html)). It also makes the result easy to read: one line of policy and one list.

`action.d` has two nftables actions, and both just include `nftables.conf` with one setting changed:

| Action | Its only line | What a ban blocks |
|---|---|---|
| `nftables-multiport` | `type = multiport` | the jail's ports only: port 22 for `sshd` |
| `nftables-allports` | `type = allports` | everything from that address |

`multiport` blocks only the service that was attacked. `jail.conf` uses `allports` for jails such as `recidive`, which reads fail2ban's own log and bans an address that keeps coming back for a week (`bantime = 1w`).

### fail2ban, sshd's penalty and pam_faillock

Three defenses count failures. They count different things:

| | Counts per | Where it refuses | Who gets around it |
|---|---|---|---|
| `pam_faillock` (PAM) | account | in the login itself: the account is locked, even for the right password | a guesser who tries many accounts |
| `PerSourcePenalties` (in `sshd` since OpenSSH 9.8) | address | inside `sshd`, for seconds to minutes (`max:600`) | anything that is not `sshd` |
| fail2ban | address | in the kernel's firewall, for as long as `bantime` says | a guesser with many addresses |

`pam_faillock` (`users-reading-pam`) protects an account wherever the guesses come from, but anyone can lock a user out on purpose. fail2ban protects the server from one noisy address, and it can watch any log: web, mail, `sshd`. Use both: one blocks the address, the other protects the account.

Standards writers care about the count per account, because an account is what a guesser is after. The National Institute of Standards and Technology (NIST) sets a ceiling of 100 failed attempts in a row on one account. It chose 100 to balance the chance of a lucky guess against the trouble of recovering a locked account ([NIST Special Publication (SP) 800-63B-4, §3.2.2](https://pages.nist.gov/800-63-4/sp800-63b.html)). The lockout problem is real enough that the module normally doesn't lock root at all, to prevent a denial of service ([pam_faillock(8)](https://man7.org/linux/man-pages/man8/pam_faillock.8.html)).

Counting per address, inside the server itself, came to OpenSSH in version 9.8 and is on by default. The developers hoped to make it much harder to find accounts with guessable passwords, or to exploit bugs in the server ([OpenSSH 9.8 release notes](https://www.openssh.com/txt/release-9.8)). It sees things no log filter can, such as a client that crashes the session, but it only knows the address it sees.

The same notes say that servers taking connections from many users, or from addresses behind address translation or a proxy, may need to adjust these settings, which is the weak spot every per-address defense shares: many people behind one address are punished together.

## Part 1 — Turn on the sshd jail

### The idea

Before you start a daemon (a background service) that changes the firewall, read what the package already set up. Then write the office's numbers into the one file that is yours.

### See it

On `srv1`:

```bash on:srv1
systemctl is-enabled fail2ban
ls /var/log/auth.log
ls /etc/fail2ban/jail.d
cat /etc/fail2ban/jail.d/defaults-debian.conf
grep -nE '^(bantime|findtime|maxretry|backend|banaction) *=' /etc/fail2ban/jail.conf
```

| Command | What it shows |
|---|---|
| `systemctl is-enabled fail2ban` | whether the service starts at boot |
| `ls /var/log/auth.log` | whether the old text log of logins exists |
| `cat …/defaults-debian.conf` | what Debian's package changed |
| `grep -nE '^(…) *=' …/jail.conf` | the five settings in the shipped file, with line numbers (`-n`) |

```text
disabled
ls: cannot access '/var/log/auth.log': No such file or directory
defaults-debian.conf
[DEFAULT]
banaction = nftables
banaction_allports = nftables[type=allports]

[sshd]
backend = systemd
journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd
enabled = true
103:bantime  = 10m
107:findtime  = 10m
110:maxretry = 5
132:backend = auto
208:banaction = iptables-multiport
```

Read it from the bottom up. `jail.conf` would ban with iptables after 5 failures, and its `sshd` jail is off. Debian's drop-in, read later, turns the `sshd` jail on, reads the journal and bans with nftables. Only the service is off. The top of `jail.conf` says it in capitals: `YOU SHOULD NOT MODIFY THIS FILE`.

**Predict.** You write `maxretry = 3` in `jail.local`. `jail.conf` says 5. Which one will the running jail use, and why?

**Task 1.** Write the office's jail in `/etc/fail2ban/jail.local`, test it, and start fail2ban now and at every boot. The file repeats Debian's `enabled`, `backend` and a `banaction`, so the office's policy is in one file and doesn't depend on a file the package owns.

```bash on:srv1
cat > /etc/fail2ban/jail.local <<'EOF'
[sshd]
enabled   = true
backend   = systemd
banaction = nftables-multiport
maxretry  = 3
findtime  = 10m
bantime   = 30m
EOF
fail2ban-client -t
systemctl enable --now fail2ban
fail2ban-client status sshd
fail2ban-client get sshd actions
```

| Command | Meaning |
|---|---|
| `[sshd]` | the lines below belong to the jail named `sshd` |
| `fail2ban-client -t` | test the configuration and start nothing (fail2ban-client(1)) |
| `systemctl enable --now fail2ban` | start the service at boot (`enable`) and now (`--now`) |
| `fail2ban-client status sshd` | the jail's counters and banned addresses |
| `fail2ban-client get sshd actions` | the actions the jail uses |

### What happened

```text
OK: configuration test is successful
Status for the jail: sshd
|- Filter
|  |- Currently failed:	0
|  |- Total failed:	0
|  `- Journal matches:	_SYSTEMD_UNIT=ssh.service + _COMM=sshd
`- Actions
   |- Currently banned:	0
   |- Total banned:	0
   `- Banned IP list:	
The jail sshd has the following actions: nftables-multiport
```

The jail runs. `Journal matches` shows it reads the journal entries of `ssh.service`, as Debian's drop-in said. `Currently failed` counts the failures still inside `findtime`; `Total failed` counts every one since the jail started. The card shows where each running value came from. `fail2ban-client get sshd maxretry` prints `3`, and `findtime` and `bantime` come back in seconds: `600` and `1800`.

<details class="deeper"><summary>Going deeper: the plus sign in the journal match</summary>

The journal match has two conditions joined by a plus sign. In the journal's language that sign means "or", so an entry counts if it comes from the SSH service or from a process named sshd ([journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html)).

The first half matters more than it seems to. OpenSSH 9.8 split the server in two: a small program that listens, and a separate one, sshd-session, that handles each connection. Some log messages now carry the second name ([OpenSSH 9.8 release notes](https://www.openssh.com/txt/release-9.8)). You will see that name in Part 2's journal lines. A match on the process name alone would miss them. The match on the service still catches them, because both programs run inside it.

</details>

```show
title: "Where the sshd jail gets its settings"
text: "Step through the three files fail2ban reads for the sshd jail on srv1, then the values the running jail reports."
simplifies: "Five settings of many; jail.d/*.local files are left out, since srv1 has none. Values from this lab's run."
scene:
  - {type: table, from: "hardening-ssh-fail2ban capture run on srv1, fail2ban 1.1.0-8"}
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hardening-ssh-fail2ban capture run on srv1, fail2ban 1.1.0-8"}
tables:
  "sshd jail settings":
    columns: [setting, jail.conf, defaults-debian.conf, jail.local]
    rows:
      - [enabled, "false", "true", "true"]
      - [backend, auto, systemd, systemd]
      - [banaction, iptables-multiport, nftables, nftables-multiport]
      - [maxretry, "5", "", "3"]
      - [bantime, 10m, "", 30m]
simulate:
  - caption: "jail.conf comes first. On its own it leaves the sshd jail off, guesses the backend and bans with iptables after 5 failures."
    mark: {"sshd jail settings": {enabled: {jail.conf: bad}, banaction: {jail.conf: muted}}}
  - caption: "Debian's jail.d/defaults-debian.conf is read next and replaces three values: the jail is on, it reads the journal, and it bans with nftables."
    mark: {"sshd jail settings": {enabled: {jail.conf: null, defaults-debian.conf: ok}, backend: {defaults-debian.conf: ok}, banaction: {jail.conf: null, defaults-debian.conf: ok}}}
  - caption: "jail.local is read last, so its values win: 3 failures, a 30-minute ban, and the multiport nftables action named in full."
    mark: {"sshd jail settings": {maxretry: {jail.local: ok}, bantime: {jail.local: ok}, banaction: {jail.local: ok}}}
  - caption: "The running jail agrees. fail2ban-client reports times in seconds: 600 for 10m, 1800 for 30m."
    run:
      cmd: "for k in maxretry findtime bantime actions; do fail2ban-client get sshd $k; done"
      out: |
        3
        600
        1800
        The jail sshd has the following actions: nftables-multiport
      hl: {"1800": ok, "nftables-multiport": ok}
```

```quiz
question: "An upgrade of the fail2ban package replaces jail.conf. What happens to the office's maxretry = 3?"
choices:
  - text: "Nothing: it is in jail.local, which the package doesn't ship and which is read after jail.conf"
    correct: true
    why: "Later files replace earlier values, and .local files are the administrator's own."
  - text: "It goes back to 5, because jail.conf is the main file"
    why: "jail.conf is read first, so any later file's value replaces it."
  - text: "fail2ban refuses to start until the two files agree"
    why: "Different values are normal; the last one read is used."
```

## Part 2 — The assessor's test: a ban from ws1

### The idea

A defense you haven't seen work is a guess. The assessor makes three failed logins from `ws1`, the way a script would, and checks that `ws1` is shut out.

### How a ban happens

1. `sshd` logs a line for each failure. For an account that doesn't exist, that's `Invalid user admin from 192.168.1.20 port …`.
2. The jail's filter matches the line and takes the address from it (`Found 192.168.1.20` in `/var/log/fail2ban.log`).
3. At the third match within `findtime`, the jail runs `actionban`. That adds `192.168.1.20` to the nftables set `addr-set-sshd`.
4. From then on, the kernel answers every new TCP connection from `ws1` to port 22 with a reject, before `sshd` sees it.

**Predict.** After the ban, Alice tries her key, which `srv1` would accept. What will her `ssh` print? Will `ping` still work?

**Task 2.** On `ws1`, ask for three accounts that don't exist. Then try Alice's key login, a plain TCP connection and a ping:

```bash on:ws1
for u in admin oracle test; do ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new $u@srv1 true; done
su - alice -c 'ssh -n -o BatchMode=yes -o ConnectTimeout=5 alice@srv1 hostname'
timeout 5 bash -c '</dev/tcp/192.168.1.10/22' && echo open || echo closed
ping -c2 -W1 192.168.1.10 | tail -2
```

| Part of the commands | Meaning |
|---|---|
| `for u in admin oracle test; do … $u@srv1 …; done` | one login attempt for each name |
| `-n`, `-o BatchMode=yes` | read no input and never prompt, so each attempt fails at once (ssh(1), ssh_config(5)) |
| `-o ConnectTimeout=5` | give up after 5 seconds if nothing answers |
| `-o StrictHostKeyChecking=accept-new` | save `srv1`'s key if it is new (lab 1) |
| `timeout 5 bash -c '</dev/tcp/192.168.1.10/22'` | bash opens a TCP connection to port 22 and closes it: `open` if it connects |
| `ping -c2 -W1` | two pings, waiting at most one second for each |

### What happened

On `ws1`:

```text
admin@srv1: Permission denied (publickey).
oracle@srv1: Permission denied (publickey).
test@srv1: Permission denied (publickey).
ssh: connect to host srv1 port 22: Connection refused
bash: connect: Connection refused
closed
2 packets transmitted, 2 received, 0% packet loss, time 1062ms
```

The three attempts failed like any other (the first time, `ssh` also says it saved `srv1`'s key). Then even Alice's good key is refused, and this time not by `sshd`: `Connection refused` means the TCP connection never opened. Ping still works, because the ban covers TCP port 22 only. Now read it on `srv1`:

```bash on:srv1
journalctl -u ssh --since -5min --no-pager | grep 'Invalid user'
grep -E 'Found|Ban' /var/log/fail2ban.log
fail2ban-client status sshd
fail2ban-client get sshd banip --with-time
nft list table inet f2b-table
```

| Command | What it shows |
|---|---|
| `journalctl -u ssh --since -5min …` | `sshd`'s own lines from the last five minutes |
| `grep -E 'Found\|Ban' /var/log/fail2ban.log` | each match fail2ban found, and the ban |
| `get sshd banip --with-time` | each banned address, when the ban started, its length and when it ends |
| `nft list table inet f2b-table` | the table the action made: the set and the rule (nft(8)) |

```text
Dec 26 01:05:13 srv1 sshd-session[730]: Invalid user admin from 192.168.1.20 port 36758
Dec 26 01:05:13 srv1 sshd-session[732]: Invalid user oracle from 192.168.1.20 port 36762
Dec 26 01:05:13 srv1 sshd-session[734]: Invalid user test from 192.168.1.20 port 36770
2026-12-26 01:05:14,086 fail2ban.filter         [642]: INFO    [sshd] Found 192.168.1.20 - 2026-12-26 01:05:13
2026-12-26 01:05:14,097 fail2ban.filter         [642]: INFO    [sshd] Found 192.168.1.20 - 2026-12-26 01:05:13
2026-12-26 01:05:14,099 fail2ban.filter         [642]: INFO    [sshd] Found 192.168.1.20 - 2026-12-26 01:05:13
2026-12-26 01:05:14,256 fail2ban.actions        [642]: NOTICE  [sshd] Ban 192.168.1.20
Status for the jail: sshd
|- Filter
|  |- Currently failed:	0
|  |- Total failed:	3
|  `- Journal matches:	_SYSTEMD_UNIT=ssh.service + _COMM=sshd
`- Actions
   |- Currently banned:	1
   |- Total banned:	1
   `- Banned IP list:	192.168.1.20
192.168.1.20 	2026-12-26 01:05:13 + 1800 = 2026-12-26 01:35:13
table inet f2b-table {
	set addr-set-sshd {
		type ipv4_addr
		elements = { 192.168.1.20 }
	}

	chain f2b-chain {
		type filter hook input priority filter - 1; policy accept;
		tcp dport 22 ip saddr @addr-set-sshd reject with icmp port-unreachable
	}
}
```

Follow one address through four places:

- **sshd's log.** Three `Invalid user` lines from `192.168.1.20` in the same second.
- **fail2ban's log.** Three `Found` lines, then `Ban` a fifth of a second later. `Currently failed` is back to 0: the failures were used up by the ban.
- **The ban's clock.** It started at the last failure and lasts 1800 seconds, to 01:35:13.
- **The kernel.** The table `f2b-table` didn't exist before the first ban. Its chain is hooked to `input`, the packets for `srv1` itself, at priority `filter - 1`, so it runs just before ordinary filter chains. The rule rejects TCP to port 22 from any address in `@addr-set-sshd`, with an Internet Control Message Protocol (ICMP) "port unreachable", which `ws1`'s `ssh` reports as `Connection refused`.

The missing table before the first ban isn't a fault. The action's setup commands run on demand, at the first ban, unless you turn that off ([nftables.conf](https://github.com/fail2ban/fail2ban/blob/1.1.0/config/action.d/nftables.conf)). So an empty firewall listing on a new server doesn't tell you that fail2ban is broken. Ask the jail instead.

Rejecting is a choice too. The action could drop the packets silently, and the client would wait until it gave up. A reject sends an error back ([nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html)). TCP treats "port unreachable" as a hard error, one that should end the attempt ([Request for Comments (RFC) 1122 §4.2.3.9](https://www.rfc-editor.org/rfc/rfc1122.html#page-103)), which is why Alice got her answer at once.

The lesson's own reasoning on the trade: a drop costs a script more time, and a reject costs a wrongly banned colleague less confusion.

Look at what the rule doesn't say, as well. It has no condition about new connections, so it matches every TCP packet to port 22 from that address, including those of a session that was already open. sshd's own penalty is gentler here: it leaves connections in progress alone ([sshd_config(5)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html)).

<details class="deeper"><summary>Going deeper: which failures count</summary>

The assessor's test asks for accounts that don't exist, and that detail matters. The filter treats different failures differently. An invalid user name counts. A refused public key for an account that does exist isn't counted by default ([filter.d/sshd.conf](https://github.com/fail2ban/fail2ban/blob/1.1.0/config/filter.d/sshd.conf)). Debian 13's packaged copy of the filter keeps the same default and differs only in the daemon name and the journal match ([Debian's fail2ban 1.1.0-8](https://sources.debian.org/src/fail2ban/1.1.0-8/config/filter.d/sshd.conf/)).

The filter's comments don't say why. A likely thought, and only the lesson's own reasoning, is that an SSH client may offer several keys before it reaches the right one, so a refused key is a normal part of a good login. The consequence is worth remembering when you test a jail: three tries with the wrong key for a real account may ban nobody, and the jail is still working as designed.

</details>

<details class="deeper"><summary>Going deeper: who keeps the clock</summary>

nftables can expire the members of a set by itself, if the set is given a timeout ([nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html)). The set on your screen has no timeout. It holds an address and nothing about when it leaves, so the clock is fail2ban's own, and fail2ban removes the address when the time is up.

That ties the bans to the service. When fail2ban shuts down, the action empties the set ([nftables.conf](https://github.com/fail2ban/fail2ban/blob/1.1.0/config/action.d/nftables.conf)). An orderly stop therefore fails open: nobody stays locked out, and nobody is kept out either. A crash would be different, in the lesson's own reasoning, because the emptying step never runs and the addresses stay in the set with nobody to remove them.

</details>

```show
title: "Three failures, then a ban"
text: "Step through the assessor's test: three logins from ws1 for accounts that don't exist, then Alice's own login."
simplifies: "The key exchange before each refusal is left out. Lines and times are from this lab's run on srv1."
scene:
  type: ladder
  from: "hardening-ssh-fail2ban capture run (ws1 and srv1), fail2ban 1.1.0-8, OpenSSH 10.0"
  parties: [{ws1: ws1}, {nft: srv1 nftables}, {sshd: srv1 sshd}, {f2b: fail2ban}]
simulate:
  - caption: "ws1 asks for the account admin. sshd refuses and logs Invalid user admin from 192.168.1.20. fail2ban reads the line from the journal: 1 failure."
    send:
      - {from: ws1, to: sshd, label: "ssh admin@srv1", time: "01:05:13"}
      - {from: sshd, to: ws1, label: "Permission denied (publickey)"}
      - {from: sshd, to: f2b, label: "Invalid user admin from 192.168.1.20"}
    mark: {f2b: "1 of 3"}
  - caption: "oracle and test fail the same way, in the same second. Each line is a match for the same address."
    send:
      - {from: ws1, to: sshd, label: "ssh oracle@srv1, ssh test@srv1"}
      - {from: sshd, to: f2b, label: "Invalid user oracle, test"}
    mark: {f2b: {text: "3 of 3", tone: warn}}
  - caption: "The third match within findtime reaches maxretry. fail2ban runs actionban: nft add element … { 192.168.1.20 }."
    send:
      - {from: f2b, to: nft, label: "add 192.168.1.20 to addr-set-sshd", time: "01:05:14"}
    mark: {f2b: {text: "Ban 192.168.1.20", tone: bad}, nft: {text: "1 address", tone: bad}}
  - caption: "Alice tries her key, which sshd would accept. Her first TCP packet matches the ban, and nftables rejects it with ICMP port unreachable: sshd never sees it, and ssh prints Connection refused."
    send:
      - {from: ws1, to: nft, label: "TCP to port 22"}
      - {from: nft, to: ws1, label: "ICMP port unreachable"}
    mark: {nft: {text: "reject", tone: bad}, ws1: {text: "Connection refused", tone: bad}}
```

```quiz
question: "ws1 is banned. Which of these still works from ws1 to srv1?"
choices:
  - text: "ping, because the nftables rule matches only TCP to port 22"
    correct: true
    why: "nftables-multiport bans the jail's port; ping is ICMP, not TCP."
  - text: "Alice's key login, because the ban only stops wrong passwords and unknown users"
    why: "The ban is on the address: the kernel refuses every new connection to port 22 from it."
  - text: "Nothing: a ban drops every packet from the address"
    why: "That would be nftables-allports; this jail uses multiport."
```

## Part 3 — Lift a ban, and never ban the admins

### The idea

Bans hit the wrong people too: a colleague with a typo in a script, or an administrator testing. You need two tools: lifting one ban now, and an address that is never banned.

### How it works

| Tool | What it does (fail2ban-client(1), jail.conf(5)) |
|---|---|
| `fail2ban-client set sshd unbanip <IP>` | runs `actionunban` at once: removes the address from the set |
| `ignoreip` | addresses and networks the jail never bans. Matching lines are logged as `Ignore` and not counted |
| `ignoreself` | on by default: never ban `srv1`'s own addresses |

The administrators reach `srv1` from the jump host `bast1`, so `192.168.1.30` goes on the list. Keep it short: every address there is one that may guess for ever. Put `ignoreip` in `[DEFAULT]` so a jail you add later gets it too, and list `127.0.0.1/8` and `::1`, the loopback addresses, too, as the commented `#ignoreip` line in `jail.conf` suggests.

**Task 3.** On `srv1`, lift `ws1`'s ban and look again. Then check from `ws1`:

```bash on:srv1
fail2ban-client set sshd unbanip 192.168.1.20
fail2ban-client status sshd
nft list set inet f2b-table addr-set-sshd
```

```bash on:ws1
timeout 5 bash -c '</dev/tcp/192.168.1.10/22' && echo open || echo closed
```

**Task 4.** On `srv1`, add the jump host to `ignoreip` at the top of `jail.local`, and make fail2ban read its files again with `fail2ban-client reload`:

```bash on:srv1
sed -i '1i [DEFAULT]\nignoreip = 127.0.0.1/8 ::1 192.168.1.30\n' /etc/fail2ban/jail.local
fail2ban-client reload
fail2ban-client get sshd ignoreip
```

`sed -i '1i …'` inserts the text before line 1 of the file, in place (`-i`); each `\n` starts a new line. Then, on `bast1`, run the assessor's test, four times this time:

```bash on:bast1
for u in admin oracle test guest; do ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new $u@192.168.1.10 true; done
timeout 5 bash -c '</dev/tcp/192.168.1.10/22' && echo open || echo closed
```

```bash on:srv1
fail2ban-client status sshd
grep Ignore /var/log/fail2ban.log
```

### What happened

The unban, on `srv1` and then `ws1`:

```text
1
Status for the jail: sshd
|- Filter
|  |- Currently failed:	0
|  |- Total failed:	3
|  `- Journal matches:	_SYSTEMD_UNIT=ssh.service + _COMM=sshd
`- Actions
   |- Currently banned:	0
   |- Total banned:	1
   `- Banned IP list:	
table inet f2b-table {
	set addr-set-sshd {
		type ipv4_addr
	}
}
open
```

`1` is the number of addresses unbanned. The set is empty but stays, ready for the next ban, and `ws1` connects again. `Total banned` still remembers the ban, and `fail2ban.log` has `Unban 192.168.1.20`.

Lifting the ban through fail2ban, rather than deleting the address from the set by hand, keeps the two records in step. The kernel only knows the set. fail2ban also keeps its own list, with the times, and a change made behind its back would leave that list wrong.

The jump host:

```text
These IP addresses/networks are ignored:
|- 127.0.0.0/8
|- ::1
`- 192.168.1.30
admin@192.168.1.10: Permission denied (publickey).
oracle@192.168.1.10: Permission denied (publickey).
test@192.168.1.10: Permission denied (publickey).
guest@192.168.1.10: Permission denied (publickey).
open
2026-12-26 01:06:49,743 fail2ban.filter         [642]: INFO    [sshd] Ignore 192.168.1.30 by ip
2026-12-26 01:06:49,744 fail2ban.filter         [642]: INFO    [sshd] Ignore 192.168.1.30 by ip
2026-12-26 01:06:49,744 fail2ban.filter         [642]: INFO    [sshd] Ignore 192.168.1.30 by ip
2026-12-26 01:06:49,744 fail2ban.filter         [642]: INFO    [sshd] Ignore 192.168.1.30 by ip
```

Four failures from `bast1`, one more than `maxretry`, and its port 22 is still open. The filter still matched every line, but each one was logged as `Ignore … by ip` and never counted. `sshd` refused all four as before: `ignoreip` exempts an address from bans, not from logging in properly.

```show
title: "Unban ws1, then exempt the jump host"
text: "Step through Tasks 3 and 4: srv1 lifts ws1's ban, then reads ignoreip and ignores bast1's failures."
simplifies: "fail2ban-client status is cut to its two ban counters. Outputs are from this lab's run."
scene:
  - {type: terminal, id: srv, host: "root@srv1: ~", prompt: "#", from: "hardening-ssh-fail2ban capture run on srv1, fail2ban 1.1.0-8"}
  - {type: terminal, id: cli, host: "root@ws1 and root@bast1", prompt: "#", from: "hardening-ssh-fail2ban capture run on ws1 and bast1"}
simulate:
  - caption: "unbanip runs the action's unban command, nft delete element. It prints how many addresses it unbanned."
    run:
      srv:
        cmd: "fail2ban-client set sshd unbanip 192.168.1.20"
        out: |
          1
        hl: {"1": ok}
  - caption: "The set addr-set-sshd is empty now. The table and its rule stay, ready for the next ban."
    run:
      srv:
        cmd: "nft list set inet f2b-table addr-set-sshd"
        out: |
          table inet f2b-table {
          	set addr-set-sshd {
          		type ipv4_addr
          	}
          }
        hl: {"type ipv4_addr": ok}
  - caption: "ws1 can open a TCP connection to port 22 again."
    run:
      cli:
        cmd: "timeout 5 bash -c '</dev/tcp/192.168.1.10/22' && echo open || echo closed"
        out: |
          open
        hl: {"open": ok}
  - caption: "After the reload, the jail ignores the loopback addresses and the jump host."
    run:
      srv:
        cmd: "fail2ban-client get sshd ignoreip"
        out: |
          These IP addresses/networks are ignored:
          |- 127.0.0.0/8
          |- ::1
          `- 192.168.1.30
        hl: {"192.168.1.30": ok}
  - caption: "bast1 fails four times, more than maxretry. fail2ban logs each match as Ignore, so the port stays open."
    run:
      cli:
        cmd: "for u in admin oracle test guest; do ssh … $u@192.168.1.10 true; done; timeout 5 bash -c …"
        out: |
          admin@192.168.1.10: Permission denied (publickey).
          guest@192.168.1.10: Permission denied (publickey).
          open
        hl: {"open": ok}
      srv:
        cmd: "grep Ignore /var/log/fail2ban.log | tail -n 1"
        out: |
          2026-12-26 01:06:49,744 fail2ban.filter         [642]: INFO    [sshd] Ignore 192.168.1.30 by ip
        hl: {"Ignore 192.168.1.30 by ip": info}
```

```quiz
question: "Why put the jump host in ignoreip rather than unbanning it whenever it gets banned?"
choices:
  - text: "A ban cuts the administrators off at the moment they may need srv1, and only someone already logged in can lift it"
    correct: true
    why: "unbanip needs a root shell on srv1; the jump host is how administrators get one."
  - text: "ignoreip also lets the jump host log in with a password"
    why: "ignoreip only stops bans; sshd still refuses every login that isn't a good key."
  - text: "unbanip works only after bantime ends"
    why: "unbanip lifts the ban at once."
```

## Summary

- fail2ban reads a log, finds addresses that keep failing, and has the firewall refuse them for a while.
- A jail joins a filter, one or more actions, a place to read and three numbers: how many failures, within what time, and how long the ban lasts.
- Later files replace earlier ones, the opposite of sshd. You put the office's numbers in a local file that a package upgrade doesn't touch.
- A ban adds an address to a named set in nftables. The rule itself never changes.
- You caused a ban with three failed logins and followed it through sshd's log, fail2ban's log and the kernel's set.
- The ban covers TCP port 22 only, so ping still worked, and even a good key was refused because the refusal is by address.
- You lifted the ban through fail2ban, which keeps its own list in step with the kernel's, and exempted the administrators' jump host.
- Bans only keep the noise down; on this server the keys do the protecting.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Filter | Regular expressions that recognize a failed login in a log line | What fail2ban does |
| Action | The commands that ban and unban an address | What fail2ban does |
| Jail | One filter, its actions, where to read, and the numbers | What fail2ban does |
| Backend | Where the jail reads its log lines, here the systemd journal | What fail2ban does |
| maxretry | How many failures ban an address | The three numbers |
| findtime | The window in which those failures must fall | The three numbers |
| bantime | How long the ban lasts | The three numbers |
| Named set | A list of addresses in nftables that a rule looks up | How the nftables action bans |
| Per-source penalty | sshd's own refusal of an address that keeps failing | fail2ban, sshd's penalty and pam_faillock |
| ignoreip | The addresses and networks a jail never bans | Part 3 |

## Verify

```console
labctl check hardening-ssh-fail2ban
```

The **Checks** panel runs the same checks.

## Security lens

- An address you ignore can guess for ever. Keep `ignoreip` short, and check it with `fail2ban-client get sshd ignoreip` after every change.
- An exemption covers one defense only. sshd's own penalties don't read fail2ban's list. OpenSSH has a separate exemption list, meant for cases such as a set of trusted management addresses ([OpenSSH 9.8 release notes](https://www.openssh.com/txt/release-9.8)). If a jump host is still refused for a while after many failures, look there next.
- A guesser with many addresses never reaches `maxretry` from any one of them. `fail2ban-client status sshd` shows `Total failed` rising while `Total banned` stays low. Turning passwords off (lab 2) is what makes guessing hopeless; fail2ban only cuts the noise.
- Someone who can forge an address could get a colleague banned. TCP needs a full handshake before `sshd` logs anything, so that's hard for SSH, but it's a reason to keep bans timed instead of permanent.
- Read the bans: `grep -E 'Ban|Unban' /var/log/fail2ban.log` lists who was shut out and when. A ban on an address of your own network is worth a question.

## Further consideration

1. `bantime.increment` (commented out in `jail.conf`) makes each new ban of the same address longer. What would you gain, and what would a colleague with a broken script lose?
2. With `nftables-allports`, a banned address can't reach any service on `srv1`. When is that better than banning port 22 alone?

## Reference

- [jail.conf(5)](https://manpages.debian.org/trixie/fail2ban/jail.conf.5.en.html): the order of `jail.conf`, `jail.d/*.conf`, `jail.local` and `jail.d/*.local`, "don't edit .conf"; `findtime`, `maxretry`, `bantime`, time units, `backend` (`systemd`, `journalmatch`), `ignoreip`, `ignoreself`, `banaction`; filters (`failregex`, `<HOST>`) and actions (`actionstart`, `actionban`, `actionunban`) (Introduction, Concepts, Parts 1, 3)
- [fail2ban-client(1)](https://manpages.debian.org/trixie/fail2ban/fail2ban-client.1.en.html): `-t`, `status`, `get … actions`, `get … banip --with-time`, `get … ignoreip`, `set … unbanip`, `reload` (Parts 1–3)
- fail2ban 1.1.0's own files on `srv1`, read in the lab: `jail.conf` (its header and defaults), `jail.d/defaults-debian.conf`, `action.d/nftables.conf`, `nftables-multiport.conf`, `nftables-allports.conf` and `filter.d/sshd.conf`; and the [fail2ban project](https://github.com/fail2ban/fail2ban) (Concepts, Part 1)
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): tables, base chains (`type filter hook input priority`), named sets and `@set` lookups, `reject` (Concepts, Part 2)
- [sshd_config(5), PerSourcePenalties](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html) and the [OpenSSH 9.8 release notes](https://www.openssh.com/txt/release-9.8): `sshd`'s own per-address penalty; `sshd -T` on `srv1` showed its values (Concepts)
- [pam_faillock(8)](https://manpages.debian.org/trixie/libpam-runtime/pam_faillock.8.en.html): failures counted per account (Concepts)
- [ssh(1)](https://manpages.debian.org/trixie/openssh-client/ssh.1.en.html) and [ssh_config(5)](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html): `-n`, `BatchMode`, `ConnectTimeout`, `StrictHostKeyChecking` (Part 2)
- [bash(1), /dev/tcp redirections](https://manpages.debian.org/trixie/bash/bash.1.en.html) and [timeout(1)](https://manpages.debian.org/trixie/coreutils/timeout.1.en.html): the TCP connection test (Parts 2, 3)
- [journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html): `-u`, `--since`, `--no-pager` (Part 2)
- [journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html), description: the plus sign as a logical "or" (Part 1)
- fail2ban 1.1.0 on GitHub, [README](https://github.com/fail2ban/fail2ban/blob/1.1.0/README.md) and [changelog](https://github.com/fail2ban/fail2ban/blob/1.1.0/ChangeLog): the original author, the first releases, and what the project says it can't do (Introduction, Concepts)
- fail2ban 1.1.0 on GitHub, [iptables.conf](https://github.com/fail2ban/fail2ban/blob/1.1.0/config/action.d/iptables.conf), [nftables.conf](https://github.com/fail2ban/fail2ban/blob/1.1.0/config/action.d/nftables.conf) and [filter.d/sshd.conf](https://github.com/fail2ban/fail2ban/blob/1.1.0/config/filter.d/sshd.conf), plus [Debian's packaged filter.d/sshd.conf](https://sources.debian.org/src/fail2ban/1.1.0-8/config/filter.d/sshd.conf/): one rule per address, setup at the first ban, emptying the set at shutdown, and which failures count (Concepts, Part 2)
- [OpenSSH 9.8 release notes](https://www.openssh.com/txt/release-9.8): why the penalties exist, shared addresses, the exemption list, and the split into two programs (Concepts, Part 1, Security lens)
- [NIST SP 800-63B-4](https://pages.nist.gov/800-63-4/sp800-63b.html), Digital Identity Guidelines: Authentication and Authenticator Management, §3.2.2: the limit of 100 failed attempts and the reason for it (Concepts)
- [pam_faillock(8)](https://man7.org/linux/man-pages/man8/pam_faillock.8.html), man7.org: why root is normally not locked (Concepts)
- [RFC 1122](https://www.rfc-editor.org/rfc/rfc1122.html#page-103), Requirements for Internet Hosts, §4.2.3.9: port unreachable as a hard error for TCP (Part 2)
