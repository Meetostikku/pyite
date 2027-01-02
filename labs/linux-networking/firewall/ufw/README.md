# ufw: Ubuntu's and Debian's simple firewall front end

## Introduction

**What it is.** **ufw**, the Uncomplicated Firewall, is a firewall front end: you say what to allow in short
commands, and it writes the kernel's rules for you. `hostnet-reading-netfilter` tells where netfilter and its
front ends came from. This Introduction tells ufw's own part.

**The problem it solves.** Learning iptables, the older command for writing Linux firewall rules, takes time, and Ubuntu's own
wiki calls starting out with iptables alone "a daunting task"
([Ubuntu wiki, "UncomplicatedFirewall"](https://wiki.ubuntu.com/UncomplicatedFirewall)). The lesson's own reasoning
follows: a firewall that is too hard to set up is likely to be left off. ufw was planned as a friendlier language on top
of iptables.

**Where it came from.** In October 2007 Rick Clark registered a plan for a friendlier language on top of iptables, modeled on
the syntax of PF, OpenBSD's packet filter
([Launchpad blueprint](https://blueprints.launchpad.net/ubuntu/+spec/ubuntu-firewall)). Jamie Strandboge did the
work. His January 2008 announcement set two goals: easy for end users, "while at the same time not get in the
sysadmin's way" ([ubuntu-server list](https://lists.ubuntu.com/archives/ubuntu-server/2008-January/001132.html)).
The Ubuntu wiki says ufw has been available by default since Ubuntu 8.04 LTS (long-term support).

**Where this lab fits.** This is the third lab of the series on host firewalls, Network Address Translation (NAT)
and proxies. You hand `srv1` over from the nftables ruleset you wrote in `hostnet-firewall-nftables` to ufw,
after `hostnet-firewall-firewalld` did the same job with zones on a Red Hat-style server.
`hostnet-firewall-forwarding-nat` comes next, on the office gateway.

## Before you start

- `hostnet-firewall-nftables`: base chains, policies, connection tracking, `/etc/nftables.conf`. This lab replaces
  the ruleset you wrote there.
- `services-reading-netfilter-conntrack`: the hooks and connection states that every Linux firewall tool writes to.

## Scenario

`srv1` has the nftables input chain you wrote by hand. The office now runs more Debian and Ubuntu servers, and the
team wants one short, readable way to manage all of their firewalls: **ufw**. You hand `srv1` over to ufw without
losing what it protected, then narrow Secure Shell (SSH) to the office local area network (LAN) and put a rate
limit on it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, ufw 0.36.2) | the server you configure: nginx on 80, sshd on 22 | `eth1` `192.168.10.10/24` |
| `ws1` | Linux (Debian 13) | the administrator's workstation | `eth1` `192.168.10.20/24` |
| `gw1` | Linux (Debian 13) | the office gateway; here, just another address on the LAN | `eth2` `192.168.10.1/24`; `eth1` `203.0.113.1/24` |
| `el1` | Linux (AlmaLinux 10) | the second web server, firewalld from `hostnet-firewall-firewalld`; here, a client on the LAN | `eth1` `192.168.10.11/24` |
| `ext1` | Linux (Debian 13) | a web server on the Internet, used in later labs | `eth1` `203.0.113.10/24` |
| `sw1` | Linux bridge | the LAN switch | — |

> **What's real here.** `srv1` is a Linux container on the lab's virtual machine. ufw, its rule files and the
> iptables rules it writes are the real Debian packages, and they filter real packets in the virtual machine's
> kernel. Every `nc` and `curl` is real traffic.

> **Two things differ from a real server:**
>
> - **Log lines stay hidden.** The kernel writes firewall log lines only for its own first network namespace,
>   not for a container's, so that containers can't flood the host's log (kernel documentation,
>   `nf_log_all_netns`). Part 3 sets ufw's logging level and reads ufw's counters instead of log lines.
> - **No one on the Internet can reach `srv1` yet.** `gw1` doesn't route until `hostnet-firewall-forwarding-nat`,
>   so "from the LAN only" is read in ufw's rules here; every client you can test from is on the LAN.

## Concepts for this lab

### ufw: rules in plain words

In `hostnet-firewall-nftables` you wrote the rules yourself, chain by chain. **ufw**, the "uncomplicated
firewall", is Ubuntu's firewall tool, packaged in Debian too. You tell it what to allow in short commands such as
`ufw allow 80/tcp`, and it writes and loads the real rules for you (ufw(8)).

Think of it as a receptionist with a guest list. You tell the receptionist "let the web in" and "SSH only for
people from the office". The receptionist turns that into the building's actual door rules.

**What it leaves out.** The simple commands are not meant to cover everything a Linux firewall can do. The manual
says so openly: they are an easy way to add and remove simple rules (ufw(8)). That is the bargain. The everyday
cases become one readable line, and for unusual ones you go a level down, to the rule files described below.

ufw is not a daemon, a program that keeps running. Each `ufw` command rewrites its rule files and reloads the
kernel's rules, then exits. At boot, `ufw.service` loads the same files again if ufw is enabled.

If you come from firewalld, notice what is missing. ufw keeps no separate running and saved copies for you to
compare, so there is nothing to forget to save. The cost is that there is no trial run either: a rule you add to an
active ufw takes effect and is saved in the same step, and a reboot won't undo a mistake. The pages used here don't
say why ufw went without a daemon, so take this as the lesson's own comparison.

### One host, one firewall manager

A tool that manages a firewall assumes it owns it, and two of them on one host fight:

- **nftables.service** loads `/etc/nftables.conf`, which starts with `flush ruleset`. That line removes every
  table in the kernel, the tables ufw wrote included. One `systemctl reload nftables`, or the next boot, would
  silently wipe ufw's rules.
- **Both apply.** A packet that ufw accepts can still be dropped by the old `inet filter` table, because each
  base chain on a hook gets its say, and a drop in either one is final (nft(8), "Overall evaluation of the ruleset").

So the hand-over has an order: stop and disable the old manager, then enable the new one. Stopping
`nftables.service` runs `nft flush ruleset`, which is why it must come first.

### What ufw writes underneath

ufw drives `iptables` and `ip6tables`. On Debian 13 those commands are **iptables-nft**: they take the old iptables
syntax and write nftables rules into tables named `filter`, in the `ip` and `ip6` families. `nft list ruleset`
shows those tables, with a warning that iptables-nft manages them.

Why keep an old command that writes to a new system? Because years of scripts and tools, ufw among them, speak
iptables. The translating versions were made to help administrators move over, and the main idea was that each old
program could simply be replaced by a link to the new one
([xtables-nft(8)](https://manpages.debian.org/trixie/iptables/xtables-nft.8.en.html)). ufw didn't have to be
rewritten to end up in nftables. The price is a ruleset that is harder to read in its nftables form, and one you
shouldn't edit there.

ufw builds its own chains, all named `ufw-…`, and the kernel's `INPUT` chain jumps to them in a fixed order
(ufw-framework(8); `iptables -S` on the lab):

| Chain | Comes from | Holds |
|---|---|---|
| `ufw-before-input` | `/etc/ufw/before.rules` | ufw's own basics: loopback, replies (`RELATED,ESTABLISHED`), four kinds of Internet Control Message Protocol (ICMP) message, ping among them, Dynamic Host Configuration Protocol (DHCP) replies; its last rule jumps to `ufw-user-input` |
| `ufw-user-input` | `/etc/ufw/user.rules` | your rules, in the order `ufw status numbered` lists them |
| `ufw-after-input` | `/etc/ufw/after.rules` | Windows file-sharing and broadcast noise, sent straight to the policy so it isn't logged |
| `ufw-after-logging-input` | the logging level | logs what is about to be blocked, `[UFW BLOCK]` |
| the `INPUT` chain's policy | the default policy, `DROP` | what happens to everything else |

`/etc/ufw/user.rules` is a file ufw writes; you change it with `ufw` commands, not an editor.

**Why three layers?** The manual says the before files are evaluated before the rules you add with the ufw command, and
the after files after them (ufw-framework(8)). Your own rules therefore sit in the middle, like the filling of a
sandwich. Why it was built that way is the lesson's own reasoning: the first layer can hold what almost every host needs
and hardly anyone would think to ask for, such as letting replies back in, without which the server can't even finish a
download it started itself.

The manual also says ufw can take full advantage of netfilter's power and flexibility, and these files are where rules
go that the simple commands don't cover (ufw(8), ufw-framework(8)).

There is a catch worth remembering when something behaves oddly. The status command lists only rules added with the
ufw command, not those in the rule files (ufw-framework(8)). A packet can therefore be accepted or dropped by a rule
that the status never shows.

### Default policies

A **default policy** is the answer for traffic no rule names. ufw has one per direction (ufw(8)):

| Direction | Debian's default | Means |
|---|---|---|
| incoming | deny | drop what comes in, unless a rule allows it |
| outgoing | allow | let the host's own programs talk to anyone |
| routed | deny (forwarding is off anyway) | traffic passing through the host |

`deny` drops silently. `reject` sends an error back so the sender knows at once (ufw(8)).

The manual lists these defaults without arguing for them, so the reasoning here is the lesson's own. A policy decides
what happens when somebody forgets a rule. If incoming traffic is denied by default, a forgotten rule means a service
that doesn't answer, and a user complains within the hour. If it were allowed by default, a forgotten rule would mean
an open port, and nobody complains about that.

Outgoing traffic gets the opposite treatment because a server's own
programs constantly need to look up names, fetch updates and set the clock. The cost is that a program that shouldn't
be there can talk to the outside just as freely.

### Rules: first match wins

Each rule has an action, `allow`, `deny`, `reject` or `limit`, and says what it matches: a port, a protocol, a
source address. ufw reads its rules top to bottom, and "the first match wins" (ufw(8)). Put specific rules before
general ones. `ufw allow` adds a rule at the end; `ufw insert N` puts one at position N.

Stopping at the first match is what makes exceptions possible. "Block this one address, let everyone else in" is
two rules, and the narrow one has to be asked first. It also means you can work out any packet's fate with a finger on
the list, moving down until something fits. The cost is that a rule can be perfectly correct and never be reached,
because a broader one above it answers first. ufw won't point that out; you'll have to watch for it in Part 3.

With Internet Protocol version 6 (IPv6) enabled, as it is by default, a rule without an address is written twice:
once for IPv4 and once for IPv6, shown with `(v6)` in `ufw status` (ufw(8)).

The second copy matters more than it looks. IPv4 and IPv6 are two separate ways into the same server, and the older
iptables tools handle each with its own command and its own table. Someone who carefully closes a port by hand for IPv4
can leave it wide open on IPv6 and never notice. By writing both copies from one command, ufw takes that chore, and
that mistake, away from you.

## Part 1 — Handing srv1 over to ufw

### The idea

`srv1` must keep doing what it does: answer the web, drop everything else that's new. The team also wants SSH open
while they move over, so nobody locks themselves out. That's three statements: deny incoming, allow `80/tcp`,
allow `22/tcp`.

### See it

First look at what `srv1` runs now: the old firewall's service, and ufw's state.

```bash on:srv1
systemctl is-enabled nftables
nft list tables
ufw status verbose
```

- `systemctl is-enabled nftables` says whether the old ruleset loads at boot.
- `nft list tables` lists every table in the kernel, whoever wrote it.
- `ufw status verbose` prints ufw's state, its default policies and its rules (ufw(8)).

```text
enabled
table inet filter
Status: inactive
```

`nftables.service` still loads `/etc/nftables.conf` at boot, its `inet filter` table is in the kernel, and ufw is
installed but inactive.

```show
title: "srv1: from nftables.service to ufw"
text: "Step through Task 1 on srv1: who owns the firewall after each command."
simplifies: "From this lab's run; only the kernel tables and the two services are shown, not the rules inside them."
scene: {type: table, from: "hostnet-firewall-ufw Task 1 on srv1: systemctl, nft list tables, ufw status verbose (this lab's run)"}
tables:
  "srv1's firewall":
    columns: [piece, state]
    rows:
      - ["nftables.service", "enabled"]
      - ["table inet filter", "loaded: policy drop"]
      - ["ufw", "Status: inactive"]
      - ["tables ip filter, ip6 filter", "-"]
simulate:
  - caption: "Before Task 1, nftables.service owns srv1's firewall. Enabling ufw now would put a second set of base chains on the same input hook, and the next load of /etc/nftables.conf would flush ufw's tables away."
    mark: {"srv1's firewall": {"nftables.service": warn}}
  - caption: "systemctl disable --now nftables: the service stops, and its stop command runs nft flush ruleset. The kernel has no rules at all for a moment, and nothing loads the old file at boot."
    tables: {"srv1's firewall": {set: [["nftables.service", "disabled, inactive"], ["table inet filter", "gone (flushed)"]]}}
    mark: {"srv1's firewall": {"nftables.service": ok, "table inet filter": muted}}
  - caption: "ufw default and ufw allow save the policies and four rules (two of them v6) in ufw's files. ufw is still inactive. Its calls to iptables-nft already created the ip filter and ip6 filter tables, but no ufw chain hooks into them yet."
    tables: {"srv1's firewall": {set: [["ufw", "inactive, 4 rules saved"], ["tables ip filter, ip6 filter", "created, no ufw chains"]]}}
  - caption: "ufw --force enable loads the rules through iptables-nft. The ip filter and ip6 filter tables now hold ufw's chains. The task's next command, systemctl enable ufw.service, makes a boot load them again."
    tables: {"srv1's firewall": {set: [["ufw", "Status: active"], ["tables ip filter, ip6 filter", "ufw-* chains, INPUT policy DROP"]]}}
    mark: {"srv1's firewall": {"ufw": ok, "tables ip filter, ip6 filter": ok}}
```

**Predict.** `ufw status` will list `80/tcp` and `22/tcp`. How many lines of rules will it print for the two?

**Task 1.** Stop and disable the old ruleset, set ufw's defaults, allow the web and SSH by port, and enable ufw:

```bash on:srv1
systemctl disable --now nftables.service
ufw default deny incoming
ufw default allow outgoing
ufw allow 80/tcp
ufw allow 22/tcp
ufw --force enable
systemctl enable ufw.service
ufw status verbose
```

| Command | What it does |
|---|---|
| `systemctl disable --now nftables.service` | no load at boot (`disable`), and stop it now (`--now`); its stop runs `nft flush ruleset` |
| `ufw default deny incoming` | the policy for new incoming traffic: drop (ufw(8), `default`) |
| `ufw default allow outgoing` | `srv1`'s own programs may reach anyone |
| `ufw allow 80/tcp` | let in Transmission Control Protocol (TCP) port 80, from anywhere; `80/tcp` is `PORT/PROTOCOL` |
| `ufw allow 22/tcp` | the same for SSH's port |
| `ufw --force enable` | load the rules now, and mark ufw enabled in `/etc/ufw/ufw.conf`; `--force` skips the question ufw asks when run over SSH (ufw(8)) |
| `systemctl enable ufw.service` | load them at every boot: the service reads `ufw.conf` and loads the rules if ufw is enabled; this lab's image ships it disabled |

```text
Removed '/etc/systemd/system/sysinit.target.wants/nftables.service'.
Default incoming policy changed to 'deny'
(be sure to update your rules accordingly)
Default outgoing policy changed to 'allow'
(be sure to update your rules accordingly)
Rules updated
Rules updated (v6)
Rules updated
Rules updated (v6)
Firewall is active and enabled on system startup
Synchronizing state of ufw.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable ufw
Created symlink '/etc/systemd/system/multi-user.target.wants/ufw.service' → '/usr/lib/systemd/system/ufw.service'.
Status: active
Logging: on (low)
Default: deny (incoming), allow (outgoing), deny (routed)
New profiles: skip

To                         Action      From
--                         ------      ----
80/tcp                     ALLOW IN    Anywhere
22/tcp                     ALLOW IN    Anywhere
80/tcp (v6)                ALLOW IN    Anywhere (v6)
22/tcp (v6)                ALLOW IN    Anywhere (v6)
```

Now from `gw1`, another address on the LAN:

```bash on:gw1
curl -s -m3 http://192.168.10.10/
nc -zv -w2 192.168.10.10 22
nc -zv -w2 192.168.10.10 2222
```

- `curl -s -m3 URL` fetches the page quietly (`-s`), giving up after 3 seconds (`-m3`).
- `nc -zv -w2 HOST PORT` tries a TCP connection without sending data (`-z`), says what happened (`-v`), and gives up
  after 2 seconds (`-w2`). It starts with a synchronize (SYN) segment, the first packet of every TCP connection.

```text
srv1: you are 192.168.10.1, X-Forwarded-For: 
Connection to 192.168.10.10 22 port [tcp/ssh] succeeded!
nc: connect to 192.168.10.10 port 2222 (tcp) timed out: Operation now in progress
```

### What happened

**Four lines for two rules.** That answers the prediction: each rule without an address is written for IPv4 and
again for IPv6, marked `(v6)`.

**Two switches for boot.** `ufw enable` printed `enabled on system startup`: it set `ENABLED=yes` in
`/etc/ufw/ufw.conf`. `systemctl enable` linked `ufw.service` into `multi-user.target`, so that a boot runs it and it
reads that setting. Debian's preset for it is enabled (`systemctl status ufw` says `preset: enabled`); this lab's image turned it off.

**Rules first, then the switch.** ufw let you add rules while it was still inactive, and that is deliberate. Enabling
it clears and rebuilds its chains, which the manual calls necessary for a consistent state, and that may drop existing
connections, SSH among them. So ufw accepts rules beforehand, to be sure the door you need is open the moment the
firewall comes up ([ufw(8), "Remote management"](https://manpages.debian.org/trixie/ufw/ufw.8.en.html)). Later rule
additions and removals don't clear the chains.

**The defaults are in the status.** `Default: deny (incoming), allow (outgoing), deny (routed)` is the whole policy
in one line. Nothing reaches `srv1` unless a rule above says so.

**gw1 now reaches SSH.** Under the old chain only `ws1` could; `22/tcp` from anywhere opens it to the whole LAN,
which Part 2 narrows. Port 2222 still times out: the policy drops it silently, exactly as before.

**The order mattered.** Enabling ufw first and stopping `nftables.service` second would have flushed ufw's new
tables, leaving `srv1` with no firewall at all while ufw's own files still say it is enabled.

> **Think about it:** `ufw enable` asks before it runs over SSH. What could the answer cost you on a server you
> only reach by SSH, if `22/tcp` weren't allowed yet?

```quiz
question: "Why must nftables.service be stopped before ufw is enabled, and not after?"
choices:
  - text: "Stopping it runs nft flush ruleset, which would remove the tables ufw had just written"
    correct: true
    why: "flush ruleset clears every table in the kernel, whichever tool made it; ufw would be marked enabled with no rules loaded."
  - text: "ufw refuses to enable while nftables.service is running"
    why: "ufw doesn't check for other firewall services; that is why the order is up to you."
  - text: "It doesn't matter: ufw and nftables.service write to the same table"
    why: "They use different tables, inet filter and ip/ip6 filter, and both get a say on each packet."
```

```quiz
question: "ufw default deny incoming is set and no rule allows port 8080. What does a client trying srv1's port 8080 see?"
choices:
  - text: "A timeout: deny drops the packet without an answer"
    correct: true
    why: "deny drops silently; reject would answer with an error (ufw(8))."
  - text: "Connection refused, because nothing listens on 8080"
    why: "The SYN never reaches the TCP stack; the policy drops it first."
  - text: "No route to host"
    why: "That is an ICMP error, which a reject rule sends; deny sends nothing."
```

## Part 2 — App profiles and one subnet

### The idea

`22/tcp` from anywhere is more than SSH needs. The administrators sit on the office LAN, `192.168.10.0/24`, and SSH
should answer nobody else. Two ufw features make that rule shorter and safer to read.

**Application profiles.** A package can tell ufw which ports its program uses, in a small file in
`/etc/ufw/applications.d` (ufw(8), "Application integration"). The SSH server package ships one named `OpenSSH`.
`ufw app list` lists the profiles, and `ufw app info NAME` prints one. A rule can then name the program instead of
the port: if the port ever changes, the profile changes with it.

The people who know a program's ports best are the ones who package it, so the profile comes with the package.

Notice what a profile does not do: it doesn't open anything. The original plan for ufw records the principle. A package
should *declare* that it offers a service on some port, and should not specify firewall rules; what to do about it is
left to a central policy ([Launchpad blueprint](https://blueprints.launchpad.net/ubuntu/+spec/ubuntu-firewall)).
Otherwise, installing a package would be enough to open your firewall.

<details class="deeper"><summary>Going deeper: the people behind application profiles</summary>

When Strandboge announced this feature in August 2008, one administrator wrote back that it had
once taken him a while to find out which ports Samba, the file-sharing server, needed, and that what he found online was
apparently wrong or out of date
([ubuntu-hardened list](https://lists.ubuntu.com/archives/ubuntu-hardened/2008-August/000388.html)). The principle that a
package declares a service rather than opening it is older than the feature. The 2007 plan quotes it from an email by a
developer known as mdz ([Launchpad blueprint](https://blueprints.launchpad.net/ubuntu/+spec/ubuntu-firewall)).

</details>

The cost is one more step for you. That holds for changes too: after a profile is edited, its update command, described
in ufw(8), has to run before existing rules follow the new ports.

**Rule numbers.** `ufw status numbered` prints each rule with its position, `[ 1]`, `[ 2]` and so on. `ufw delete N`
removes rule N (ufw(8)). Two things to keep in mind:

- After each delete, the rules below move up one, so the numbers change. Read the list again before the next one.
- A `(v6)` copy is a rule of its own with its own number. Deleting by number removes one rule;
  `ufw delete allow 22/tcp`, the rule written out, removes both copies (ufw(8)).

The new rule uses ufw's longer form, which reads like a sentence:

```text
ufw allow from 192.168.10.0/24 to any app OpenSSH
```

`from ADDRESS` is the source, `to any` means any of `srv1`'s own addresses, and `app OpenSSH` is the profile's
ports. A rule with an IPv4 source is written for IPv4 only.

### See it

```bash on:srv1
ufw app list
ufw app info OpenSSH
ls /etc/ufw/applications.d
ufw status numbered
```

The two lists are shortened here (`...`); this run listed 43 profiles.

```text
Available applications:
  AIM
  Bonjour
  ...
  Nginx Full
  Nginx HTTP
  Nginx HTTPS
  Nginx QUIC
  OpenSSH
  ...
Profile: OpenSSH
Title: Secure shell server, an rshd replacement
Description: OpenSSH is a free implementation of the Secure Shell protocol.

Port:
  22/tcp
nginx
openssh-server
ufw-bittorent
ufw-chat
...
ufw-webserver
Status: active

     To                         Action      From
     --                         ------      ----
[ 1] 80/tcp                     ALLOW IN    Anywhere
[ 2] 22/tcp                     ALLOW IN    Anywhere
[ 3] 80/tcp (v6)                ALLOW IN    Anywhere (v6)
[ 4] 22/tcp (v6)                ALLOW IN    Anywhere (v6)
```

```show
title: "ufw status numbered, before and after Task 2"
text: "Step through Task 2's deletes and the new rule. The numbers move after each delete."
simplifies: "From this lab's run; ufw status numbered as srv1 printed it, the action and source columns shortened."
scene: {type: table, from: "hostnet-firewall-ufw Task 2 on srv1: ufw status numbered after each command (this lab's run)"}
tables:
  "ufw status numbered":
    columns: [number, rule, from]
    rows:
      - ["[ 1]", "80/tcp ALLOW IN", "Anywhere"]
      - ["[ 2]", "22/tcp ALLOW IN", "Anywhere"]
      - ["[ 3]", "80/tcp (v6) ALLOW IN", "Anywhere (v6)"]
      - ["[ 4]", "22/tcp (v6) ALLOW IN", "Anywhere (v6)"]
      - ["[ 5]", "-", "-"]
simulate:
  - caption: "The list after Task 1. The two SSH rules are 2 and 4: one for IPv4, one for IPv6."
    mark: {"ufw status numbered": {"[ 2]": warn, "[ 4]": warn}}
  - caption: "ufw --force delete 4 removes the IPv6 copy first. Deleting the higher number first leaves the lower numbers where they were."
    tables: {"ufw status numbered": {set: [["[ 4]", "-", "-"]]}}
    mark: {"ufw status numbered": {"[ 4]": null, "[ 2]": warn}}
  - caption: "ufw --force delete 2 removes the IPv4 rule, and 80/tcp (v6) moves up from 3 to 2."
    tables: {"ufw status numbered": {set: [["[ 2]", "80/tcp (v6) ALLOW IN", "Anywhere (v6)"], ["[ 3]", "-", "-"]]}}
    mark: {"ufw status numbered": {"[ 2]": info}}
  - caption: "ufw allow from 192.168.10.0/24 to any app OpenSSH: the new rule is IPv4 only, because its source is an IPv4 subnet. ufw keeps IPv4 rules above the IPv6 ones, so it is listed as number 2."
    tables: {"ufw status numbered": {set: [["[ 2]", "OpenSSH ALLOW IN", "192.168.10.0/24"], ["[ 3]", "80/tcp (v6) ALLOW IN", "Anywhere (v6)"]]}}
    mark: {"ufw status numbered": {"[ 2]": ok, "[ 3]": null}}
```

**Predict.** You delete rule 2 first. Which rule is number 4 afterwards?

**Task 2.** Delete both `22/tcp` rules by number, higher number first, and allow SSH by its profile from the LAN:

```bash on:srv1
ufw status numbered
ufw --force delete 4
ufw --force delete 2
ufw allow from 192.168.10.0/24 to any app OpenSSH
ufw status numbered
```

- `ufw --force delete N` deletes rule N; without `--force`, ufw shows the rule and asks `Proceed with operation (y|n)?`
  first. Check the number against the list you just read.
- If your list numbers differ from this run's, use yours: delete the two `22/tcp` lines.

```text
Rule deleted (v6)
Rule deleted
Rule added
Status: active

     To                         Action      From
     --                         ------      ----
[ 1] 80/tcp                     ALLOW IN    Anywhere
[ 2] OpenSSH                    ALLOW IN    192.168.10.0/24
[ 3] 80/tcp (v6)                ALLOW IN    Anywhere (v6)
```

Try SSH's port from `el1`, which is on the LAN:

```bash on:el1
nc -zv -w2 192.168.10.10 22
```

```text
Ncat: Version 7.92 ( https://nmap.org/ncat )
Ncat: Connected to 192.168.10.10:22.
Ncat: 0 bytes sent, 0 bytes received in 0.03 seconds.
```

### What happened

**Higher number first.** That answers the prediction: had you deleted 2 first, `22/tcp (v6)` would have moved up to
3, and number 4 would have been nothing at all, or the wrong rule on a longer list. Deleting from the bottom up keeps
the numbers you read valid.

**The profile is the port.** `OpenSSH` stands for `22/tcp`, so `el1`'s SYN met rule 2 and sshd answered. A rule that
names a profile still turns into a port rule in the kernel; Part 3 shows it.

**Nothing outside the LAN matches.** A SYN to port 22 from any address outside `192.168.10.0/24` meets no rule and
falls to the policy, deny. `ws1`, `gw1` and `el1` are all inside the subnet, which is the point.

```quiz
question: "ufw status numbered lists [ 2] 22/tcp and [ 4] 22/tcp (v6). You run ufw --force delete 2, then ufw --force delete 4. What happened?"
choices:
  - text: "The second delete hit whatever had moved up to number 4, or nothing, not 22/tcp (v6)"
    correct: true
    why: "After the first delete every rule below moves up by one; 22/tcp (v6) was number 3 by then."
  - text: "Both SSH rules are gone"
    why: "Rule numbers are positions, read again after each change."
  - text: "ufw refuses, because the numbers changed"
    why: "ufw deletes whatever is at that position now; only the prompt (without --force) shows which rule."
```

## Part 3 — Rate limiting, logging, and the chains underneath

### The idea

Anyone on the LAN can now try passwords against sshd as fast as the network carries them. A **rate limit** slows
that down without closing the door. `ufw limit` is an `allow` with a counter: ufw "will deny connections if an IP
address attempts to initiate 6 or more connections within 30 seconds" (ufw(8)). An administrator who opens a session
or two never notices; a script trying one password per connection is stopped after five.

Why count connections, when the real problem is wrong passwords? The lesson's own reasoning: connections are all a
packet filter can see. SSH encrypts the login, so the firewall can't tell a wrong password from a right one, or an
attacker from a colleague whose backup script opens many sessions. What it can see is pace.

That makes the limit cheap, since sshd never even hears about the refused attempts, and it also makes it blunt. The
manual gives the numbers, 6 connections in 30 seconds, without saying why those were chosen, or whether they can be
changed (ufw(8)).

The short form `ufw limit ssh` limits `22/tcp` from anywhere. Here you keep the LAN-only source, so the rule is
`ufw limit from 192.168.10.0/24 to any app OpenSSH`.

First match wins, so the limit only works if no `allow` for the same traffic sits above it. Rule 2, the allow from
Part 2, would catch every SSH SYN first, and the limit would never count one. The allow must go.

**Logging** is set by level (ufw(8)):

| Level | Logs |
|---|---|
| `off` | nothing ufw manages |
| `low` | packets the policy blocks, rate limited, and packets of rules marked `log` |
| `medium` | `low`, plus INVALID packets, new connections, and allowed packets the policy doesn't cover, all rate limited |
| `high`, `full` | more, with less rate limiting; they "may quickly fill up your disk" (ufw(8)) |

Every step up is a trade between seeing more and drowning in it. The manual warns that levels above medium may quickly
fill up your disk (ufw(8)) and leaves the rest to you; the following is the lesson's own reasoning.

Think about who writes a firewall's log: strangers do. Anyone who can send you packets can make you write lines. Without
a rate limit, a flood of junk could fill the disk, and the one line you needed would be buried under it. What you lose is
completeness, so a rate-limited log tells you that something is happening, not exactly how often. For counting, use the
counters.

ufw writes the levels as `LOG` rules with prefixes, which you'll find in `/etc/ufw/user.rules`: `[UFW BLOCK]`,
`[UFW ALLOW]`, `[UFW LIMIT BLOCK]`, and at `medium` also `[UFW AUDIT]` for each new connection. On a real host those
lines land in `journalctl -k`; in this lab the kernel keeps them back (see What's real
here), so you read ufw's counters instead.

**Underneath** each rule is an iptables rule in a `ufw-…` chain. The limit becomes three rules: one that records
each new connection's source in a list, one that sends the source to `ufw-user-limit` once it has 6 entries in 30
seconds, and one that accepts the rest. That list is kept by the iptables `recent` match (iptables-extensions(8)).

The match gives the filter a small memory of who has been knocking. Its manual's own example is a list of misbehaving
addresses that, once caught, are ignored from then on. The order of the three rules has a consequence: the attempt
is written down *before* it is judged, so refused attempts count too. A script that keeps hammering keeps itself
locked out, while a person who waits half a minute gets back in.

A memory keyed on the source address has a weak spot as well. The manual warns that somebody could send packets with a
faked source address, to get an innocent one locked out
([iptables-extensions(8)](https://manpages.debian.org/trixie/iptables/iptables-extensions.8.en.html)). It is one more
reason to keep this rule limited to the LAN, as you do here.

**Predict.** `ws1` opens eight SSH connections, one right after another. How many succeed, and what does `nc` say
for the others: timed out, or something else?

**Task 3.** Find the allow rule's number and delete it, add the limit, and raise logging to `medium`:

```bash on:srv1
ufw status numbered
ufw --force delete 2
ufw limit from 192.168.10.0/24 to any app OpenSSH
ufw logging medium
ufw status verbose
```

- `ufw --force delete 2` removes the `OpenSSH ALLOW IN 192.168.10.0/24` rule. Check the number in your list first.
- `ufw limit …` adds the same rule with the action `limit`.
- `ufw logging medium` sets the level, saved in `/etc/ufw/ufw.conf`.

```text
Rule deleted
Rule added
Logging enabled
Status: active
Logging: on (medium)
Default: deny (incoming), allow (outgoing), deny (routed)
New profiles: skip

To                         Action      From
--                         ------      ----
80/tcp                     ALLOW IN    Anywhere
22/tcp (OpenSSH)           LIMIT IN    192.168.10.0/24
80/tcp (v6)                ALLOW IN    Anywhere (v6)
```

Now eight quick connections from `ws1`:

```bash on:ws1
for i in 1 2 3 4 5 6 7 8; do nc -zv -w2 192.168.10.10 22; done
```

The loop runs the same `nc` eight times, `i` counting from 1 to 8.

```text
Connection to 192.168.10.10 22 port [tcp/ssh] succeeded!
Connection to 192.168.10.10 22 port [tcp/ssh] succeeded!
Connection to 192.168.10.10 22 port [tcp/ssh] succeeded!
Connection to 192.168.10.10 22 port [tcp/ssh] succeeded!
Connection to 192.168.10.10 22 port [tcp/ssh] succeeded!
nc: connect to 192.168.10.10 port 22 (tcp) failed: Connection refused
nc: connect to 192.168.10.10 port 22 (tcp) failed: Connection refused
nc: connect to 192.168.10.10 port 22 (tcp) failed: Connection refused
```

```show
title: "ws1's eight connections against the limit rule"
text: "Step through ws1's SYNs to port 22: what the recent list holds for 192.168.10.20, and what each SYN gets."
simplifies: "From this lab's run; only each connection's first packet is shown, and the 30-second window starts at the first one."
scene:
  type: ladder
  parties: [ws1, srv1]
  from: "hostnet-firewall-ufw Task 3: nc from ws1, iptables -L ufw-user-limit on srv1"
tables:
  "srv1: recent list for 192.168.10.20":
    columns: [connections in 30 s, verdict]
    rows: []
simulate:
  - caption: "SYN 1: the first limit rule records 192.168.10.20 in the list. It has 1 entry, fewer than 6, so the last rule accepts it and sshd answers."
    send: [{from: ws1, to: srv1, label: "SYN 1 :22", color: "#e8590c"}, {from: srv1, to: ws1, label: "SYN-ACK", color: "#c2255c", at: 1.2}]
    tables: {"srv1: recent list for 192.168.10.20": {set: [["1", "accept"]]}}
  - caption: "SYNs 2 to 5: each adds an entry, 5 now, still under 6. All accepted."
    send: [{from: ws1, to: srv1, label: "SYN 2–5 :22", color: "#e8590c"}, {from: srv1, to: ws1, label: "SYN-ACK ×4", color: "#c2255c", at: 1.2}]
    tables: {"srv1: recent list for 192.168.10.20": {set: [["2 to 5", "accept"]]}}
  - caption: "SYN 6: the list now has 6 entries within 30 seconds. The second rule sends it to ufw-user-limit, which rejects it: an ICMP port-unreachable comes back, and nc prints Connection refused at once."
    send: [{from: ws1, to: srv1, label: "SYN 6 :22", color: "#c92a2a"}, {from: srv1, to: ws1, label: "ICMP port unreachable", color: "#c92a2a", at: 1.2}]
    tables: {"srv1: recent list for 192.168.10.20": {set: [["6", "reject (ufw-user-limit)"]]}}
  - caption: "SYNs 7 and 8 are rejected the same way. ws1 stays limited until fewer than 6 of its attempts are younger than 30 seconds."
    send: [{from: ws1, to: srv1, label: "SYN 7, 8 :22", color: "#c92a2a"}, {from: srv1, to: ws1, label: "ICMP ×2", color: "#c92a2a", at: 1.2}]
    tables: {"srv1: recent list for 192.168.10.20": {set: [["7, 8", "reject"]]}}
```

Read the chains ufw wrote for the limit, and their counters:

```bash on:srv1
iptables -S ufw-user-input
iptables -L ufw-user-limit -v -n
nft list ruleset | grep -c ufw-
```

- `iptables -S CHAIN` prints a chain's rules in the form you would type them.
- `iptables -L CHAIN -v -n` lists them with packet and byte counters (`-v`), addresses as numbers (`-n`).
- `nft list ruleset | grep -c ufw-` counts the lines of the nftables ruleset that mention a ufw chain.

The long lines are wrapped here.

```text
-N ufw-user-input
-A ufw-user-input -p tcp -m tcp --dport 80 -j ACCEPT
-A ufw-user-input -s 192.168.10.0/24 -p tcp -m tcp --dport 22 -m conntrack --ctstate NEW
   -m recent --set --name DEFAULT --mask 255.255.255.255 --rsource -m comment --comment "\'dapp_OpenSSH\'"
-A ufw-user-input -s 192.168.10.0/24 -p tcp -m tcp --dport 22 -m conntrack --ctstate NEW
   -m recent --update --seconds 30 --hitcount 6 --name DEFAULT --mask 255.255.255.255 --rsource
   -m comment --comment "\'dapp_OpenSSH\'" -j ufw-user-limit
-A ufw-user-input -s 192.168.10.0/24 -p tcp -m tcp --dport 22 -m comment --comment "\'dapp_OpenSSH\'"
   -j ufw-user-limit-accept
Chain ufw-user-limit (1 references)
 pkts bytes target     prot opt in     out     source               destination
    3   180 LOG        all  --  *      *       0.0.0.0/0            0.0.0.0/0
          limit: avg 3/min burst 5 LOG flags 0 level 4 prefix "[UFW LIMIT BLOCK] "
    3   180 REJECT     all  --  *      *       0.0.0.0/0            0.0.0.0/0
          reject-with icmp-port-unreachable
# Warning: table ip filter is managed by iptables-nft, do not touch!
# Warning: table ip6 filter is managed by iptables-nft, do not touch!
65
```

### What happened

**Five, then refused.** That answers the prediction: SYNs 1 to 5 got through, and from the sixth on `srv1`
answered with an error, so `nc` printed `Connection refused` at once instead of waiting. A limited client knows it is
limited; ufw's limit chain uses `REJECT`, not `DROP`.

**The counter is the evidence.** `ufw-user-limit`'s first rule is the `LOG` one, the second the `REJECT`. Their
counters show the three refused SYNs, the same thing the missing `[UFW LIMIT BLOCK]` lines would have said.

**Profiles end up as ports.** In `ufw-user-input` the profile is only a comment, `dapp_OpenSSH`; the match is
`--dport 22`. The
`-m recent --set` rule records each new connection's source, and `--update --seconds 30 --hitcount 6` counts them.

**It is all nftables.** iptables-nft wrote every `ufw-…` chain into nftables tables, which is why `nft list ruleset`
shows them. It is the same kernel machinery as `hostnet-firewall-nftables`, written by a different tool.

```quiz
question: "srv1 has `ALLOW IN 192.168.10.0/24` for OpenSSH as rule 2, and you add `ufw limit from 192.168.10.0/24 to any app OpenSSH` as rule 3. Is SSH rate-limited?"
choices:
  - text: "No: every SSH SYN from the LAN matches rule 2 first and is accepted; rule 3 never sees one"
    correct: true
    why: "First match wins (ufw(8)); delete the allow, or insert the limit above it."
  - text: "Yes: limit rules always run before allow rules"
    why: "ufw reads its rules in order; the action doesn't change the order."
  - text: "Yes, but only for IPv6"
    why: "Both rules are IPv4 only, because their source is an IPv4 subnet."
```

```quiz
question: "Why does `journalctl -k` on srv1 show no `[UFW LIMIT BLOCK]` lines in this lab, although logging is medium?"
choices:
  - text: "The kernel logs firewall lines only for the host's first network namespace unless nf_log_all_netns is set, and srv1 is a container"
    correct: true
    why: "The setting keeps containers from flooding the host's log; it can only be changed on the host."
  - text: "Limit rules are never logged"
    why: "ufw-user-limit's first rule is a LOG rule with that prefix."
  - text: "medium logs only allowed packets"
    why: "medium includes everything low logs, blocked packets among them."
```

## Summary

- ufw turns short commands into real rules. It is not a daemon: each command rewrites its files, reloads the kernel's
  rules and exits.
- One host should have one firewall manager. A packet must get past every base chain on its hook, and one tool's flush
  can silently remove the other's tables.
- The hand-over has an order: stop and disable the old manager first, then enable ufw. Allow the port you need before you
  enable it.
- A default policy answers for traffic no rule names. ufw denies incoming traffic by default, silently, and allows
  outgoing traffic.
- ufw reads its rules top to bottom and the first match wins, so a broad rule above a narrow one hides it.
- A rule without an address is written twice, for IPv4 and for IPv6. Each copy has a number of its own, and the numbers
  move after every delete.
- A rate limit refuses an address that opens 6 or more connections within 30 seconds. It counts connections, not wrong
  passwords, so it slows guessing without proving who is asking.
- You moved srv1 from its hand-written ruleset to ufw, narrowed SSH to the office LAN, limited it, and found your rules
  again in the chains ufw wrote through iptables-nft.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ufw | The "uncomplicated firewall", which writes and loads rules from short commands | ufw: rules in plain words |
| iptables-nft | The iptables commands that take the old syntax and write nftables rules | What ufw writes underneath |
| Before and after rules | ufw's own rule files, evaluated before and after the rules you add | What ufw writes underneath |
| Default policy | The answer for traffic no rule names, one per direction | Default policies |
| Deny | Drop the packet without an answer | Default policies |
| Reject | Send an error back, so the sender knows at once | Default policies |
| First match wins | The first rule that fits decides, and later ones are never read | Rules: first match wins |
| Application profile | A small file from a package that names the ports its program uses | Part 2 — App profiles and one subnet |
| Rule number | A rule's position in the list, which changes when a rule above it goes | Part 2 — App profiles and one subnet |
| Rate limit | An allow with a counter, which refuses a source that connects too often | Part 3 — Rate limiting, logging, and the chains underneath |
| Logging level | How much ufw logs, from off to full | Part 3 — Rate limiting, logging, and the chains underneath |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-firewall-ufw
```

## Security lens

- Anyone who can run `ufw` as root can open any port in one short command, and `ufw status` is the only
  place it shows. Compare `ufw status numbered` with what the server should allow, and keep the rule commands in
  your configuration management rather than typed by hand.
- A second firewall tool on the same host is a silent hole or a silent outage: one tool's `flush ruleset` empties
  the other's tables, while that tool's files still say it is on. `nft list tables` shows every table, whoever wrote it.
- A rate limit slows a password-guessing script; it doesn't stop a patient one that waits 30 seconds between
  tries. SSH keys instead of passwords, and `PasswordAuthentication no` in sshd, are what stop guessing.
- `iptables -L ufw-user-limit -v -n` climbing on a quiet day means someone is hammering SSH. On a real host,
  `journalctl -k -g "UFW LIMIT BLOCK"` names the source; add a rule for it with `ufw insert 1 deny from ADDRESS`.

## Further consideration

1. ufw writes every rule with no address twice, once for IPv6. `srv1` has no IPv6 address but its link-local one.
   What would `IPV6=no` in `/etc/default/ufw` change, and what could it leave open on a host that does get an
   IPv6 address later?
2. The limit counts connections per source address. What happens to a whole office behind one network address translation (NAT) address, and
   how would you rate-limit SSH for it instead?

## Reference

- [ufw(8)](https://manpages.debian.org/trixie/ufw/ufw.8.en.html): `default` and the installed defaults, `allow`, `deny`, `reject`, `limit` (6 or more connections within 30 seconds), first match wins, `status verbose` and `status numbered`, `delete NUM` and deleting a rule written out, `insert`, `--force enable` and the prompt under SSH, application profiles in `/etc/ufw/applications.d`, `app list`, `app info`, logging levels, `(v6)` rules (Concepts, Parts 1–3)
- [ufw-framework(8)](https://manpages.debian.org/trixie/ufw/ufw-framework.8.en.html): `/etc/default/ufw`, `/etc/ufw/ufw.conf`, `before.rules`, `user.rules`, `after.rules` and the order they are read (Concepts)
- [iptables-extensions(8)](https://manpages.debian.org/trixie/iptables/iptables-extensions.8.en.html): the `recent` match, `--set`, `--update`, `--seconds`, `--hitcount`; the `LOG` and `REJECT` targets, `icmp-port-unreachable` as REJECT's default (Part 3)
- [iptables(8)](https://manpages.debian.org/trixie/iptables/iptables.8.en.html): `-S`, `-L`, `-v`, `-n` (Part 3)
- [xtables-nft(8)](https://manpages.debian.org/trixie/iptables/xtables-nft.8.en.html): iptables-nft writes nftables rules with the iptables syntax, in tables of the same names (Concepts, Part 3)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `list tables`, `list ruleset`, `flush ruleset`; "Overall evaluation of the ruleset": an accept moves on to the next base chain, a drop is final (Concepts, Part 1)
- [Linux kernel documentation, netfilter sysctl](https://docs.kernel.org/networking/netfilter-sysctl.html): `nf_log_all_netns`, logging only from the first network namespace by default (What's real here, Part 3)
- Ubuntu wiki, ["UncomplicatedFirewall"](https://wiki.ubuntu.com/UncomplicatedFirewall): why a front end to iptables, and the Ubuntu release since which ufw is available by default (Introduction)
- Launchpad, ["A tool for creating a firewall using high level language"](https://blueprints.launchpad.net/ubuntu/+spec/ubuntu-firewall), blueprint registered by Rick Clark, October 19, 2007: the PF-like syntax, packages declaring services rather than rules (Introduction; Part 2 and its Going deeper)
- Jamie Strandboge, ["ufw firewall"](https://lists.ubuntu.com/archives/ubuntu-server/2008-January/001132.html), ubuntu-server mailing list, January 29, 2008: the goals of ufw (Introduction)
- ["ufw package integration"](https://lists.ubuntu.com/archives/ubuntu-hardened/2008-August/000388.html), ubuntu-hardened mailing list, August 2008: application profiles announced, and an administrator's reply (Part 2, Going deeper)
- [nc(1), OpenBSD netcat](https://man.openbsd.org/nc.1): `-z`, `-v`, `-w` (Parts 1–3)
- [curl(1)](https://curl.se/docs/manpage.html): `-s`, `-m` (Part 1)
- Debian's `nftables.service` unit, read on the lab with `systemctl cat nftables`: `ExecStop=/usr/sbin/nft flush ruleset` (Concepts, Part 1)
- ufw's rule files, read on the lab: `/etc/ufw/before.rules`, `/etc/ufw/after.rules`, `/etc/ufw/applications.d/openssh-server` (Concepts, Part 2)
