# Securing a Linux host

## Introduction

**What hardening is, and the problem it solves.** A server on a network sits in reach of strangers. Keeping it safe is called **hardening**. You don't harden a server by adding one big lock; you reduce what can go wrong at every layer.

**Where it came from.** Notice how modest that goal is. Why not build a server with no flaws and be done? Because nobody knows how. A 1975 paper that this lesson returns to several times says so in plain words, and offers design principles instead, which tend to make flaws fewer and less serious ([Saltzer and Schroeder, 1975, §I.A.4](https://www.cs.virginia.edu/~evans/cs551/saltzer/)).

Hardening is the same bargain. You assume that something will go wrong one day, and you arrange things so that it matters less when it does. System rules that even root can't override have older, military roots: a 1972 planning study for the United States Air Force introduced one of their key ideas, told in the fold "Going deeper: where mandatory control came from" under "Two kinds of access control".

Hardening rests on four plain ideas:

- **Shrink the target:** close every door nobody uses.
- **Limit each account:** give every person and program only what its job needs.
- **Enforce system rules:** add limits that even a file's owner or root cannot override.
- **Stay patched:** install security fixes quickly, and restart running services so they use them.

**Where it's used today.** The same ideas ship switched on in the systems you will meet. Debian has started AppArmor, one of the system rule sets this lesson describes, by default since Debian 10 ([Debian wiki, AppArmor/HowToUse](https://wiki.debian.org/AppArmor/HowToUse)), and Ubuntu loads it by default too ([Ubuntu Server documentation, AppArmor](https://ubuntu.com/server/docs/how-to/security/apparmor/)). Debian's security team announces every security fix it publishes for a stable release, and recommends the `unattended-upgrades` package to install them ([Debian security information](https://www.debian.org/security/)). On the Red Hat side, the Red Hat Certified System Administrator (RHCSA) exam lists managing security, SELinux included, among its objectives ([Red Hat EX200 exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam)).

**Where this lesson fits.** This lesson explains each idea in plain English, with nothing to run. The labs in this module then put them to work on `srv1`, a Debian server, and `ws1`, a workstation next to it.

Here is where this lesson sits in the module:

```mermaid
flowchart TD
  U["users-primer<br/>(linux-users, done)"] --> P["hardening-primer<br/>(this lesson)"]
  P --> S["hardening-ssh<br/>keys, the server, tunnels"]
  S --> C["hardening-crypto<br/>certificates, GnuPG"]
  P --> M["hardening-mac<br/>AppArmor"]
  M --> R["hardening-reading-selinux<br/>(reading)"]
  S --> T["hardening-troubleshooting"]
```

## Before you start

- `users-primer`: how Linux uses accounts, groups, and file permissions to decide who may read, change, or run each file.
- **Networking basics**: an IP (Internet Protocol) address names a host, and a port number names one program listening on it.
- **Installing software**: a package is a program with its files, installed and updated by a package manager such as Debian's apt. The lesson explains the apt settings it shows.

You don't need to know any security terms; each one is explained where it first appears.

## The attack surface: every door you leave open

### What counts as a door

Think of a building. A thief can get in through a door, a window, a delivery hatch, or a ventilation shaft. The more openings you leave, the more there are to lock, watch, and repair.

The Open Worldwide Application Security Project (OWASP) uses the same picture for computer systems. The **attack surface** is every point where an attacker could get into a system or get data out.

On a Linux server, those openings are concrete things you can list:

- **Programs listening on the network.** Each open port is a door anyone on the network can knock on. Examples include the Secure Shell (SSH) server, a web server, or a forgotten database.
- **Ways to log in.** Every account that accepts a password over the network is a lock that an attacker can try to guess.
- **Programs with extra power.** A program with the `setuid` permission bit (lab `users-permissions-umask-special`) runs as its file owner—often root—no matter who starts it. A bug in that program can hand an ordinary user root access.
- **Installed software in general.** Every installed package is code that may hold a flaw, even if nobody runs it.

### Making it smaller

The cheapest defense is to close doors nobody uses. A port that isn't open can't be attacked. A package that isn't installed can't have a flaw that matters.

OWASP advises turning off features and interfaces you do not use. The Linux Professional Institute (LPI) says the same thing in LPIC-1 objective 110.2: turn off network services not in use.

In practice, ask one question for each opening: "who needs this, and from where?"

- A database used only by a web server on the same host should not listen on the network at all.
- An administrator's login is needed, but only with a key, not a password (series `hardening-ssh`).
- A test service someone installed months ago and forgot should be removed.

```show
title: "Closing the doors nobody uses"
text: "Step through an audit of one real server's openings: srv1 in hostnet-monitoring, as ss -tlnp listed its listening programs. For each, ask: who needs this, and from where?"
simplifies: "From a throwaway run of hostnet-monitoring's srv1 (ss -tlnp, nft list ruleset); its firewall is from hostnet-firewall-nftables. Docker's own name server on 127.0.0.11 is left out. The decisions are the method's, not output."
scene: {type: table, from: "hostnet-monitoring srv1 (throwaway run): ss -tlnp, nft list ruleset"}
tables:
  "srv1: ss -tlnp":
    columns: [port, program, listens on, firewall lets in, decision]
    rows:
      - ["80", nginx, "0.0.0.0 (every address)", "…", "…"]
      - ["8443", nginx, "0.0.0.0 (every address)", "…", "…"]
      - ["5432", socat (database), "0.0.0.0 (every address)", "…", "…"]
simulate:
  - caption: "ss -tlnp lists every program waiting for TCP connections: three ports, all on 0.0.0.0, every address srv1 has. Each is a door anyone who reaches srv1 can knock on."
    mark: {"srv1: ss -tlnp": {"80": warn, "8443": warn, "5432": warn}}
  - caption: "Port 80 is the web site, the reason srv1 exists. Everyone needs it, and the firewall's input chain accepts it from anywhere (tcp dport 80 accept). Keep it."
    tables: {"srv1: ss -tlnp": {set: [["80", nginx, "0.0.0.0 (every address)", anyone, keep]]}}
    mark: {"srv1: ss -tlnp": {"80": ok}}
  - caption: "Port 5432 is the accounts database. Only the application server, app1 at 192.168.1.30, needs it, and the firewall accepts it from that address alone. Better still, a database used only on its own host would not listen on the network at all."
    tables: {"srv1: ss -tlnp": {set: [["5432", socat (database), "0.0.0.0 (every address)", only 192.168.1.30, "keep, app1 only"]]}}
    mark: {"srv1: ss -tlnp": {"5432": ok}}
  - caption: "Port 8443 is a status page for the monitoring agent on ws1. No firewall rule names it, so the input policy drops it, and the agent gets no answer. One host needs it: the answer is a rule for that host, which hostnet-monitoring's Task 3 adds, not a door open to all."
    tables: {"srv1: ss -tlnp": {set: [["8443", nginx, "0.0.0.0 (every address)", "nobody (policy drop)", "allow ws1 only"]]}}
    mark: {"srv1: ss -tlnp": {"8443": warn}}
  - caption: "One question per opening, and each door is kept, narrowed to who needs it, or removed when nobody does, like a forgotten test service. Lab hardening-ssh-server hardens the login door most servers keep."
```

Look again at how the question is worded. It asks who needs a door, not who might misuse it. That is a choice, and it has a name: **fail-safe defaults**. The starting answer is "no", and someone has to give a reason for each "yes".

The reason is what happens when you make a mistake, and on a big system you will. If you list what is allowed and forget something, a person who needed it is refused and tells you the same day. If you list what is forbidden and forget something, everything seems to work, and the gap may go unnoticed. Saltzer and Schroeder, who credit the idea to E. Glaser in 1965, prefer the mistake that gets noticed ([1975, §I.A.3](https://www.cs.virginia.edu/~evans/cs551/saltzer/)).

Port 8443 in the card is that mistake in its harmless form. No rule named it, so the firewall dropped it, and the agent on the workstation got no answer. The cost is real: something legitimate was blocked until somebody added a rule. But it was the kind of fault that announces itself.

```quiz
question: "A package on srv1 has a known flaw, but its service is stopped and nobody uses it. What is the best thing to do?"
choices:
  - text: "Remove the package"
    correct: true
    why: "Code that isn't installed can't be started by mistake, pulled in by another service or used by an attacker who gets in; the attack surface shrinks."
  - text: "Nothing: a stopped service isn't reachable from the network"
    why: "It isn't listening now, but it can be started again, and a flawed program on disk can still be run by anyone who gets a foothold on the host."
  - text: "Leave it, as long as the firewall blocks its port"
    why: "A firewall hides the port from part of the network, but the flawed code is still there. Removing what nobody needs is cheaper and closes the opening for good."
```

## Least privilege: only what the job needs

### The principle

In 1975, Jerome Saltzer and Michael Schroeder set out design principles for protecting information in computer systems. Those principles are still quoted today. One of them, **least privilege**, says every user and program should work with "the least set of privileges necessary to complete the job".

You met this idea in `users-primer`. A web server runs as its own account, not as root. If a stranger takes it over, they get only what that account can touch.

The principle isn't only about attackers. Its first purpose, in the authors' words, is to limit the damage from "an accident or error". A script with a typing mistake in it deletes less when it runs as an account that owns less. There is a second gain, for the day after: when a privilege was misused, only the programs that held it need checking, so a short list of privileged programs makes a short investigation ([Saltzer and Schroeder, 1975, §I.A.3](https://www.cs.virginia.edu/~evans/cs551/saltzer/)).

The price is that somebody has to find out what each job needs, and jobs change. Give too little and the program breaks in front of its users. Give too much and nothing happens at all, which is why extra rights pile up quietly over the years. That is the lesson's own reasoning, and it is a good reason to look at old grants now and then.

Hardening applies least privilege everywhere:

- **People.** Administrators log in as themselves and use `sudo` only for commands that need root. Every privileged action is logged under their own name (lab `users-accounts-sudo`), and nobody logs in as root over the network (lab `hardening-ssh-server`).
- **Services.** Each service runs as its own account, writes only its own data, and listens only where it must.
- **Files.** Secrets such as private keys are readable only by their owner. OpenSSH even refuses to use a private key that other accounts can read (series `hardening-ssh`).
- **Keys and certificates.** A key made for one job is used for that job alone. If it leaks, the damage stays small (series `hardening-crypto`).

<details class="deeper"><summary>Going deeper: cutting root's power into pieces</summary>

Traditional UNIX makes least privilege hard, because it knows two kinds of process: root, which skips every kernel permission check, and everyone else. A program that needs one special right, such as changing the system clock, had to be given all of them.

Since version 2.2, Linux divides root's power into separate units called **capabilities**, which can be switched on and off one by one for each thread ([capabilities(7)](https://manpages.debian.org/trixie/manpages/capabilities.7.en.html)). A service can then hold the one unit it needs.

The same manual page is frank about how well that worked. One unit, the system administration capability, became the place where many unrelated rights ended up. The page says it can plausibly be called "the new root", and asks kernel developers not to add more to it. Cutting power into pieces helps only as far as the pieces stay small.

</details>

### Layers, not one wall

No single defense is perfect. A password can leak, a program can have a bug, or an administrator can make a mistake.

Hardening therefore stacks independent layers. Every layer must fail before an attacker gets far. This approach is called **defense in depth**. The picture below follows one attack through three layers.

The word that carries the weight is "independent". Two locks opened by the same key are one lock. Saltzer and Schroeder make the same point about mechanisms that need two keys: once the keys are held apart, "no single accident, deception, or breach of trust" is enough to get in, an observation they credit to R. Needham in 1973 ([1975, §I.A.3](https://www.cs.virginia.edu/~evans/cs551/saltzer/)).

So when you add a layer, ask what it has in common with the ones you have: the same password, the same administrator, the same bug.

```show
title: "One bug, three outcomes"
text: "A stranger finds a bug in srv1's web server that lets them run commands as it. Step through what they can reach as the server gains layers of protection."
simplifies: "Three cases are drawn side by side as steps; what the stranger does after getting in is reduced to reading two files."
stage:
  nodes:
    attacker: {at: [60, 150], icon: "🦹", label: "stranger"}
    web: {at: [270, 150], kind: server, label: "web server process"}
    site: {at: [520, 60], icon: "📄", label: "website files"}
    shadow: {at: [520, 240], icon: "🔒", label: "/etc/shadow"}
  links:
    - attacker-web
    - web-site
    - web-shadow
tables:
  "what the stranger gets":
    columns: [web server runs as, "reads website files?", "reads /etc/shadow (password hashes)?"]
    rows: []
simulate:
  - caption: "The stranger sends a request that triggers the bug. From now on they can run commands as the web server process."
    send: [{from: attacker, to: web, label: "crafted request", color: "#e8590c"}]
  - caption: "Case 1: the web server runs as root. The kernel's permission check is skipped for root's user identifier (UID), 0, so the stranger reads the website and the password hashes."
    send: [{from: web, to: site, label: "read", color: "#e8590c"}, {from: web, to: shadow, label: "read", color: "#e8590c", at: 0.4}]
    tables: {"what the stranger gets": {set: [["root", "yes", "yes"]]}}
  - caption: "Case 2: it runs as its own account, www-data. It may read the website, but /etc/shadow is root's and the shadow group's only: Permission denied."
    send: [{from: web, to: site, label: "read", color: "#e8590c"}]
    ports: {shadow:web: {text: "Permission denied", tone: bad}}
    tables: {"what the stranger gets": {set: [["root", "yes", "yes"], ["www-data", "yes", "no"]]}}
  - caption: "Case 3: www-data plus a mandatory access control profile that allows the web server only its own files. Even a mistake in file permissions elsewhere wouldn't let it out, and each refusal is logged."
    send: [{from: web, to: site, label: "read", color: "#e8590c"}]
    ports: {shadow:web: {text: "denied by profile, logged", tone: bad}}
    tables: {"what the stranger gets": {set: [["root", "yes", "yes"], ["www-data", "yes", "no"], ["www-data + profile", "only what the profile lists", "no, and logged"]]}}
  - caption: "The same bug, three very different outcomes. Running as its own account cut the damage to what www-data may touch; the profile cut it to the web server's own files and left a record of the attempt. Layers don't prevent the bug, they limit what it is worth."
```

```quiz
question: "An administrator says: \"Our web server runs as www-data, so a profile that limits it is pointless.\" What is wrong with that?"
choices:
  - text: "Permissions are set by whoever owns each file, so one careless chmod anywhere opens it to www-data; a profile is a second layer that doesn't depend on that"
    correct: true
    why: "Defense in depth: the account limits what the web server may touch only as far as every file's owner set the switches right. A profile set by the administrator still holds when one of them didn't."
  - text: "Nothing: running as its own account already blocks everything the web server shouldn't read"
    why: "It blocks only what the files' permissions block. Any file readable by others, by mistake or by default, is readable by www-data too."
  - text: "Profiles are needed only for services that run as root"
    why: "A profile limits a process whatever account it runs as, and it is just as useful for an ordinary account, whose reach depends on every other file's permissions."
```

## Two kinds of access control

### Discretionary: the owner decides

Everything you met in `linux-users`—owners, groups, the nine permission switches, and access control lists—is **discretionary access control (DAC)**. "Discretionary" means the file's owner decides. Whoever owns a file may change its permissions and share it with anyone.

That flexibility is also a weakness. A user who runs `chmod 666` on a file—setting read and write permission for the owner, the group, and everyone else—opens it to the whole host, and no rule stops them. A program running as that user—or an attacker who hijacked it—can do the same. Worse, root skips the DAC check altogether, so DAC puts no limit on a process running as root.

You might think the worry here is a disloyal employee who gives files away. The 1975 paper says that is not the main one. The key reason is borrowed programs: software written by someone else, which must be given your data to be useful, and which you can't fully inspect. It runs with your rights, so it can pass on whatever you could pass on ([Saltzer and Schroeder, 1975, "Discretionary and Nondiscretionary Controls"](https://www.cs.virginia.edu/~evans/cs551/saltzer/)). Almost everything on a server today is borrowed in that sense.

### Mandatory: the system decides

**Mandatory access control (MAC)** adds rules that a file's owner cannot change. The administrator writes a system-wide **policy**, and the kernel enforces it.

The SELinux Notebook, the guide to one of the two Linux systems introduced below, puts the difference plainly: under MAC, a subject (a running process, and the user behind it) cannot bypass the policy, while DAC lets users make their own decisions. A MAC policy can say "the web server may read files under the website folder and nothing else." That rule holds even if the web server runs as root, and even if someone made another file world-readable.

What you give up is convenience. Under DAC, a user who wants to share a file just does it. Under MAC, someone has to write the policy, and if the policy forgot a legitimate need, the program fails until it is changed. That is why both MAC systems below have a mode that only reports.

<details class="deeper"><summary>Going deeper: where mandatory control came from</summary>

The early work came from the United States military, which wanted people with different clearances to share one computer instead of using a separate machine for each level (Bell, 2005, section 2, in the Reference list below). In October 1972 a planning study by James P. Anderson's company, written for the Air Force's Electronic Systems Division, introduced the **reference monitor**: one mechanism that checks every use of data or programs against a list of what is allowed.

The mechanism had to meet three demands. Nobody can tamper with it, it is always invoked, and it is small enough to be analyzed and tested completely ([Orange Book, section 6.1, quoting the Anderson report](https://www.kernel.org/pub/linux/libs/security/Orange-Linux/refs/Orange/OrangeI-II-6.html)).

D. Elliott Bell and Leonard La Padula, at the MITRE Corporation, turned the policy into mathematics between 1972 and 1975. The first rule is the obvious one: you can't read above your level. Looking closer at modes of access, they found a further information-flow property that the first rule did not cover: information could be copied from one file into another with a lower label. So a second rule stops a program from copying information downward ([Bell, 2005, section 3](https://www.acsac.org/2005/papers/Bell.pdf)).

The systems on your servers are not limited to military levels. The idea that carries over is a rule about programs that the program's own user can't waive.

</details>

DAC and MAC do not replace each other; they stack. The kernel, the core of the operating system that every file access goes through, checks DAC first. Only if DAC says yes does it check the MAC policy, as the SELinux Notebook describes for SELinux. Access goes ahead only when both say yes.

Two separate lists that must both agree is an old suggestion, and it is in the 1975 paper too. The order has a more practical origin. The kernel already stopped at the first error it found, so its designers placed the extra check after the existing ones, just before the file is touched. Letting a policy also overrule a "no" would have needed many more changes to the kernel ([Wright and others, 2002, §3](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf)).

For you it means two things: adding a policy can only take access away from an ordinary file, and a request that DAC refused normally never reaches the policy, so don't look for it in the policy's log.

```mermaid
flowchart LR
  A["A process asks to open a file"] --> D{"DAC: do the owner,<br/>group and mode allow it?"}
  D -- no --> X1["Permission denied"]
  D -- yes --> M{"MAC: does the policy<br/>allow this program this access?"}
  M -- no --> X2["Permission denied,<br/>and the refusal is logged"]
  M -- yes --> OK["The file opens"]
```

### MAC on Linux: AppArmor and SELinux

The Linux kernel provides a plugin framework for these extra checks, called the **Linux Security Module (LSM)** framework. Two MAC systems built on it dominate Linux servers:

| | AppArmor | Security-Enhanced Linux (SELinux) |
|---|---|---|
| Default on | Debian since Debian 10, and Ubuntu | Red Hat Enterprise Linux (RHEL), CentOS Stream, Fedora |
| Rules are written for | one program at a time: a **profile** that attaches to a program's path, such as `/usr/bin/foo` | the whole system, one policy |
| Rules name | file paths, such as `/srv/www/**` | **labels** stored on every file and process |
| Trying out a policy | complain mode: log, don't block | permissive mode: log, don't block |
| In this module | lab `hardening-mac`, on `srv1` | the reading `hardening-reading-selinux` |

Both work the same way at heart. Each confines a program to what the rules allow and logs every refusal so you can see who tried what. Both also offer a testing mode that logs what *would* have been blocked without actually stopping the program.

Why a framework, and not simply one good system built into the kernel? Because people didn't agree on which one. A general interface that any security module can plug into avoided choosing between competing projects (the fold below tells how that was decided).

<details class="deeper"><summary>Going deeper: why Linux got a security framework</summary>

At the Linux Kernel 2.5 Summit, the United States National Security Agency (NSA) presented SELinux and argued that mainstream Linux needed such support. Linus Torvalds preferred a general interface that any security module could plug into, which avoided choosing between competing projects. He asked for it to be generic, simple and efficient. The answer was LSM, described in 2002 by Chris Wright, Crispin Cowan, James Morris, Stephen Smalley and Greg Kroah-Hartman ([Wright and others, 2002, §1–2](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf)).

</details>

The result is the table above: distributions can make different choices on the same kernel. The cost falls on you. What you learn about one system's rules doesn't carry over to the other, though the idea does.

The lab servers run Debian, so they use AppArmor. SELinux, which Red Hat Enterprise Linux uses, gets its own reading lesson later in this module.

```show
title: "The same mistake, with and without MAC"
text: "Someone made a configuration file with a database password readable by everyone. Step through the web server trying to read it, first before any MAC profile covers it, then with one. The kernel checks DAC first, then MAC."
simplifies: "The two checks are drawn as gates in a row; AppArmor and SELinux differ in how the rule is written, not in this flow."
stage:
  nodes:
    web: {at: [60, 140], kind: server, label: "web server (www-data)"}
    dac: {at: [260, 140], icon: "🛂", label: "DAC: owner, group, mode"}
    mac: {at: [460, 140], icon: "🛡️", label: "MAC policy"}
    file: {at: [660, 140], icon: "📄", label: "db.conf (rw-r--r--)"}
  links:
    - web-dac
    - dac-mac
    - mac-file
tables:
  "the request":
    columns: [check, answer, why]
    rows: []
simulate:
  - caption: "The web server asks to read db.conf. DAC, the owner-group-mode check from module 26, goes first: www-data isn't the owner or in the group, so 'others' applies, and the mode r-- lets others read."
    send: [{from: web, to: dac, label: "open db.conf, read", color: "#1c7ed6"}]
    tables: {"the request": {set: [["DAC", "yes", "others: r--"]]}}
  - caption: "No MAC profile covers the web server yet, so MAC has no rule to add and the read goes through. The password leaks."
    send: [{path: [dac, mac, file], label: "allowed", color: "#e8590c"}]
    ports: {mac:dac: {text: "no profile", tone: muted}}
    tables: {"the request": {set: [["MAC", "nothing to check", "no profile yet"]]}}
  - caption: "Now a MAC profile for the web server lists only the website folder. The same request passes DAC exactly as before, so the kernel asks the policy next."
    send: [{path: [web, dac, mac], label: "open db.conf, read", color: "#1c7ed6"}]
    ports: {mac:dac: {text: "profile loaded", tone: info}}
  - caption: "db.conf isn't in the profile. The policy says no, whatever the file's switches say, and the kernel logs the refusal for the administrator."
    ports: {mac:file: {text: "denied, logged", tone: bad}}
    links: {mac:file: blocked}
    tables: {"the request": {set: [["MAC", "no", "not in the web server's profile"]]}}
  - caption: "The mistake in db.conf's mode is still there, but this time it didn't leak the password, and the log shows someone tried. MAC is a second check that doesn't rely on every file's mode being right. You write and test a profile in lab hardening-mac."
```

```quiz
question: "A program runs as root, and a MAC policy for it allows only its own data folder. It tries to read /etc/shadow. What happens?"
choices:
  - text: "Refused by the MAC policy, and the refusal is logged"
    correct: true
    why: "Root skips the DAC check, but the MAC policy is separate and the process can't bypass it, so the access is denied."
  - text: "Allowed, because root skips every permission check"
    why: "Root skips the DAC check (owner, group, mode). The MAC policy is a different check, set by the administrator, that applies to root's processes too."
  - text: "Allowed, because the MAC check runs only if DAC refuses"
    why: "It's the other way round: MAC is asked only after DAC has said yes, and both must allow the access."
```

## Keeping up to date

### Why it matters

An attacker rarely needs a brand-new trick when an old flaw still works. When a security flaw becomes public, it gets a unique ID in the Common Vulnerabilities and Exposures (CVE) list, such as `CVE-2024-6387`, so everyone can refer to the same bug.

That sounds like a small convenience until you try to work without it. One scanner calls a flaw by one name, the vendor's notice uses another, and you have to work out whether they mean the same thing. The CVE system's purpose is exactly this: a common identifier, so that separate databases, tools and services can share what they know ([CVE Program, Frequently Asked Questions](https://www.cve.org/ResourcesSupport/FAQs)). A CVE number tells you which flaw is meant. It doesn't tell you whether your server has it, or how much it matters there.

<details class="deeper"><summary>Going deeper: when the CVE list began</summary>

The CVE system began in 1999 ([CVE Program, Frequently Asked Questions](https://www.cve.org/ResourcesSupport/FAQs)).

</details>

Once a CVE is public, attackers know about it too. The gap between a fix being published and your server installing it is the window where you stay exposed.

### How Debian ships security fixes

Debian puts security fixes in a dedicated part of its package archive, the **security suite**, hosted at `security.debian.org`. Separating security patches from regular updates lets you pull urgent fixes without waiting for a full release update.

On Debian 13 (*trixie*), the Advanced Package Tool (APT) reads its archive settings from `/etc/apt/sources.list.d/debian.sources`. The Debian 13 release notes (chapter 4, "Adding APT Internet sources") show the security suite as one stanza in that file:

```text
Types: deb
URIs: https://security.debian.org/debian-security
Suites: trixie-security
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
```

Each line tells APT one thing about where to get fixes and how to trust them:

| Field | Value in Debian 13 | What it tells APT |
|---|---|---|
| `Types` | `deb` | Download compiled binary packages (rather than source code) |
| `URIs` | `https://security.debian.org/debian-security` | Where to download the security packages |
| `Suites` | `trixie-security` | Which release's security updates to track |
| `Components` | `main non-free-firmware` | Which archive sections to include |
| `Signed-By` | `/usr/share/keyrings/debian-archive-keyring.gpg` | Which trusted key must sign the package lists |

The `pyite/linux` lab image carries the same `trixie-security` suite in its own `/etc/apt/sources.list.d/debian.sources`, pointed at Debian's main mirror (measured in the `pyite/linux` image on 15 December 2026):

```text
Types: deb
# http://snapshot.debian.org/archive/debian-security/20261123T000000Z
URIs: http://deb.debian.org/debian-security
Suites: trixie-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.pgp
```

Here, the line starting with `#` is a comment that APT ignores. The stanza uses Debian's main mirror (`http://deb.debian.org/debian-security`), includes only the `main` component, and verifies signatures with `/usr/share/keyrings/debian-archive-keyring.pgp`.

APT verifies that every downloaded package list is signed by the trusted Debian keyring named in `Signed-By`. A fake mirror therefore cannot slip in a tampered "fix." Once this entry is in place, the same `apt update` (which refreshes the local list of available packages) and `apt upgrade` (which installs newer versions of installed packages) pull in security fixes alongside regular updates. Module 28 covers APT in depth.

Signing the lists protects against two people: one who sits on the network between you and the archive, and one who breaks into a mirror and changes the files there. That is why packages can be spread over many mirrors that nobody has to trust. The manual also names the limit. The signature doesn't help if the master server that signs is broken into, or the signing key is stolen ([apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html)).

Two details of Debian's security model often surprise newcomers:

- **Version numbers don't jump.** Debian does not replace a program in a stable release with a brand-new version from the original authors (upstream). Instead, its security team **backports** the fix—copying just the security patch into the version that shipped with the release—so updates don't break existing setups.
  - A scanner that checks only upstream version numbers may falsely flag a patched Debian package.
  - To be sure, check the Debian Security Tracker, or run `apt-get changelog <package>` (which prints the Debian change log for that package) to see the entry announcing the CVE fix.
- **Support has an end date.** Debian's security team supports each stable release for three years. After that, the Debian Long Term Support (LTS) team takes over, extending support to at least five years.
  - Debian 13 was released on 9 August 2025, and its LTS period is planned to run until 30 June 2030. After that date, the server receives no more fixes and must be upgraded to a newer release.

Both details follow from a promise. People rely on the exact behavior of a stable release, so the security team's first guideline is to change as little as possible, because any change can break somebody's system ([Debian security FAQ](https://www.debian.org/security/faq)). An update that might break things is one that administrators put off, and a fix nobody dares to install protects nobody. (That last step is the lesson's own reasoning.)

Backporting costs work instead. Someone has to fit each fix into older code, and that isn't always possible: the FAQ allows for moving to a new upstream version when too much would have to be rewritten. It is also why support ends. The team says that supporting two releases at once is already difficult enough, and three isn't possible ([same FAQ](https://www.debian.org/security/faq)).

### Hearing about fixes

Every security update comes with a public notice. For a stable release, it is a **Debian Security Advisory (DSA)** posted to the `debian-security-announce` mailing list, naming the package and the CVEs fixed. Releases in their LTS years receive a **Debian LTS Advisory (DLA)** instead. Administrators subscribe to the list or watch the advisories page so they know when an urgent fix arrives.

### Installing them without waiting for a person

Reading every advisory and running `apt upgrade` by hand works on one server, not forty. Debian's security page recommends the `unattended-upgrades` package. By default, it installs security updates automatically without pulling in new features. You switch it on by running `dpkg-reconfigure unattended-upgrades` (which re-runs the package's setup prompts and writes the enable flag). Once enabled, it records what it installed in `/var/log/unattended-upgrades/` and `/var/log/dpkg.log`. The lab image leaves it out because lab containers have no internet access.

Letting a machine change itself at night is a trade, and it is fair to hesitate. An update can go wrong with nobody watching. Waiting for a person has its own risk, because the flaw is public for all that time. Two things you have just read tilt the balance on a Debian server, in the lesson's own reasoning: the automatic part is limited to security fixes, and those are written to change as little as possible. Where one hour of failure is very expensive, people often try the update on a test server first.

### A fix on disk isn't a fix in memory

There is one important catch. Updating a shared library—a code file that several programs load into memory when they start—replaces the file on disk, but programs already running keep the old copy they loaded at start-up. Until you restart those programs, the flaw remains active in memory.

The Debian wiki recommends `needrestart`, a tool that lists running services still holding old libraries. The Linux kernel itself loads at boot, so a kernel security fix only takes effect after a reboot.

Nothing on the screen warns you about this. The package manager reports the new version, the scanner that reads package versions is satisfied, and the old code goes on running. So count an update as finished when the services using it have restarted, not when the installer returns.

```show
title: "From a published flaw to a fixed server"
text: "Step through one security fix, from the advisory to the moment the running service uses it."
simplifies: "Mirrors, the signature check and the time between steps are folded in; the flaw and package names are made up."
stage:
  nodes:
    team: {at: [60, 60], icon: "🛠️", label: "Debian security team"}
    archive: {at: [300, 60], icon: "📦", label: "security.debian.org"}
    list: {at: [60, 230], icon: "📨", label: "debian-security-announce"}
    srv1: {at: [540, 60], kind: server, label: "srv1: disk"}
    proc: {at: [540, 230], icon: "⚙️", label: "srv1: running service"}
  links:
    - team-archive
    - team-list
    - archive-srv1
    - srv1-proc
tables:
  "srv1's state":
    columns: ["library on disk", "library in the running service", "exposed?"]
    rows: [["old", "old", "yes"]]
simulate:
  - caption: "A flaw in a library is published as a CVE. The security team backports the fix to Debian 13's version and uploads the package to the security suite."
    send: [{from: team, to: archive, label: "libexample 1.4-3", color: "#2b8a3e"}]
  - caption: "At the same time a DSA goes to the mailing list, naming the package, the CVE and the fixed version."
    send: [{from: team, to: list, label: "DSA", color: "#1c7ed6"}]
  - caption: "unattended-upgrades on srv1 fetches the signed package list, sees the security update and installs it. The file on disk is fixed."
    send: [{from: archive, to: srv1, label: "signed update", color: "#2b8a3e"}]
    tables: {"srv1's state": {set: [["fixed", "old", "yes: the old copy is still loaded"]]}}
  - caption: "The running service still uses the copy it loaded at start. Only a restart makes it load the fixed library, and only now is srv1 no longer exposed. needrestart lists services still holding an old library, so none is missed."
    send: [{from: srv1, to: proc, label: "restart", color: "#e8590c"}]
    ports: {proc:srv1: {text: "restarted", tone: ok}}
    tables: {"srv1's state": {set: [["fixed", "fixed", "no"]]}}
```

```quiz
question: "A scanner reports that srv1's Debian package of a program is version 1.4, while the flaw was fixed upstream in 1.6. Debian's advisory lists the fix in its package 1.4-3, which srv1 has. Is srv1 vulnerable?"
choices:
  - text: "No: Debian backported the fix into its 1.4 package"
    correct: true
    why: "Debian keeps the version a stable release shipped and adds the fix to it, so the package version, not the upstream number, says whether it's fixed."
  - text: "Yes: only version 1.6 or later has the fix"
    why: "That's true of the upstream releases, but Debian's security team applies the fix to the version in the release instead of jumping to 1.6."
  - text: "It can't be fixed without upgrading to the next Debian release"
    why: "Security fixes reach a stable release through its security suite for as long as the release is supported; no release upgrade is needed."
```

## The other layers in this module

The four ideas above come back in every lab of the module, each adding a layer to `srv1`:

- **Remote access** is the door every server keeps open. The SSH protocol encrypts it, keys replace passwords, and the server's settings decide who may come in and how (series `hardening-ssh`).
- **Encryption and signatures** protect data on the wire and on disk: a certificate proves a server's name, and a signature proves a file wasn't changed (series `hardening-crypto`).
- **Mandatory access control** confines a service to what it needs, even when it runs as root (lab `hardening-mac`, and the reading `hardening-reading-selinux`).
- **Logs** show what was tried and refused. Every lab reads them; module 31 covers the journal in depth.

Logs come with a warning as old as the principles. Saltzer and Schroeder discuss recording a break-in instead of preventing it, and are cautious: a record kept inside the computer can be undone by a clever attacker ([1975, §I.A.3](https://www.cs.virginia.edu/~evans/cs551/saltzer/)). A log is worth most when the machine that writes it can't also rewrite it, which is why larger sites send a copy to another host. The reading on file integrity later in this module takes up the same question for files.

## This module's labs

Every lab runs on the same two hosts on one local area network (LAN): `srv1` (`192.168.1.10`), the Debian 13 server you look after, and `ws1` (`192.168.1.20`), a workstation next to it.

| Lab | You will |
|---|---|
| `hardening-ssh-keys` | make a key pair on `ws1`, install the public key on `srv1`, check a host key, use the agent |
| `hardening-ssh-server` | write `sshd_config` drop-in files: no passwords, no root login, only one group |
| `hardening-ssh-transfer-tunnels` | copy files with `scp`, `sftp` and `rsync`, forward ports, and go through a jump host |
| `hardening-crypto-tls-certificates` | make a private certificate authority with `openssl`, sign a server certificate and check its chain |
| `hardening-crypto-gpg` | make GnuPG keys, sign a file and encrypt one for someone else |
| `hardening-mac` | confine a program with an AppArmor profile in complain and enforce mode, and read a denial |
| `hardening-reading-selinux` | (reading) SELinux labels, modes, booleans, port labels and denials |
| `hardening-troubleshooting` | find out why a key is refused, an admin is locked out or a copy stopped |

## Summary

- Hardening means reducing what can go wrong at every layer, because nobody knows how to build a server with no flaws.
- The attack surface is every point where an attacker could get in or get data out; the cheapest defense is to close the doors nobody uses.
- Start from no and ask who needs each door: a forgotten permission gets noticed, while a forgotten prohibition may not.
- Least privilege gives every person, program and key only what its job needs, which limits both attacks and accidents.
- Defense in depth works only when the layers are independent of each other.
- Under discretionary access control the file's owner decides, and root skips the check; under mandatory access control a system policy decides, for root's programs too. An access needs a yes from both.
- Debian backports security fixes into the version a stable release shipped, so the upstream version number alone doesn't tell you whether a package is fixed.
- A fix on disk protects nothing until the programs that loaded the old code restart, or the server reboots for a kernel fix.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hardening | Reducing what can go wrong on a server, layer by layer | What hardening means |
| Attack surface | Every point where an attacker could get into a system or get data out | What counts as a door |
| Fail-safe defaults | Starting from no, so that each permission needs a reason | Making it smaller |
| Least privilege | Giving every user and program only the rights its job needs | The principle |
| Defense in depth | Stacking independent layers, so that all must fail before an attacker gets far | Layers, not one wall |
| Discretionary access control (DAC) | The file's owner decides who may use it | Discretionary: the owner decides |
| Mandatory access control (MAC) | The administrator's system-wide policy decides, and a file's owner can't change it | Mandatory: the system decides |
| Linux Security Module (LSM) framework | The kernel's plugin framework for extra access checks | MAC on Linux: AppArmor and SELinux |
| Profile | AppArmor's rules for one program, attached to the program's path | MAC on Linux: AppArmor and SELinux |
| Common Vulnerabilities and Exposures (CVE) | A unique public ID for one security flaw | Why it matters |
| Security suite | The part of Debian's archive that carries security fixes | How Debian ships security fixes |
| Backport | A fix copied into the version a release shipped, instead of a new version | How Debian ships security fixes |

## Check your understanding

1. A colleague says "srv1 is safe, it has a strong root password". Name two openings in its attack surface that a root password doesn't protect.

   <details class="deeper"><summary>Answer</summary>

   For example: a service listening on the network with a flaw in it, a setuid program with a bug, an ordinary account with a weak password that accepts logins from the network, or an installed package nobody uses. None of them needs the root password.

   </details>

2. Why does a web server that runs as its own account still benefit from a MAC profile?

   <details class="deeper"><summary>Answer</summary>

   Its own account limits it only as far as every file's permissions are right, and any file readable by "others" is readable by it. A MAC profile, written by the administrator, limits it to what it needs whatever those switches say, and logs every refusal.

   </details>

3. Under DAC, who decides who may read a file? Under MAC?

   <details class="deeper"><summary>Answer</summary>

   Under DAC, the file's owner (and root), by setting its owner, group and mode. Under MAC, the administrator's policy, which neither the owner nor a process running as root can change on the spot.

   </details>

4. `unattended-upgrades` installed a fixed version of a library on srv1 last night. Why might the web server still be exposed this morning?

   <details class="deeper"><summary>Answer</summary>

   It loaded the old library when it started and keeps using that copy in memory until it is restarted. `needrestart` lists such processes.

   </details>

5. Why does a Debian stable server get security fixes without the version numbers jumping to the newest upstream release?

   <details class="deeper"><summary>Answer</summary>

   The Debian security team backports each fix to the version that shipped with the release, so that a security update doesn't also bring new features or changed behavior.

   </details>

## Where you'll see this

- `users-primer`, `users-accounts-sudo`, `users-permissions-umask-special`: least privilege, sudo and setuid programs from module 26.
- `hardening-ssh-keys`, `hardening-ssh-server`, `hardening-ssh-transfer-tunnels`: closing the password door and limiting who may log in.
- `hardening-crypto-tls-certificates`, `hardening-crypto-gpg`: certificates and signatures.
- `hardening-mac`: AppArmor profiles, complain and enforce mode, and a denial in the log.
- `hardening-reading-selinux`: labels, modes and denials on Red Hat systems.
- `hardening-troubleshooting`: the module's troubleshooting lab, with faults to find yourself.

## Reference

- [OWASP Attack Surface Analysis Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Attack_Surface_Analysis_Cheat_Sheet.html): the attack surface as the points where an attacker could get in and get data out; turning off features and interfaces not in use (attack surface).
- [LPIC-1 objectives version 5.0, LPI wiki](https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0): 110.2 ("Turn off network services not in use") (attack surface).
- [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the setuid bit (attack surface).
- [Saltzer and Schroeder, The Protection of Information in Computer Systems](https://www.cs.virginia.edu/~evans/cs551/saltzer/): the principle of least privilege (least privilege). Also §I.A: why flaws are reduced rather than removed, fail-safe defaults, two keys held apart, records of a compromise; and the section on discretionary and nondiscretionary controls: borrowed programs, two lists that must both agree (attack surface, layers, two kinds of access control).
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): UID 0 bypassing the kernel's permission checks (least privilege, DAC).
- [ssh(1)](https://man.openbsd.org/ssh.1): ssh ignores a private key file that others can access (least privilege).
- [shadow(5)](https://man7.org/linux/man-pages/man5/shadow.5.html): who may read `/etc/shadow` (least privilege).
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html): the owner, group and others check (DAC).
- [SELinux Notebook, Mandatory Access Control](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/mac.md): MAC against DAC, subjects can't bypass the policy, DAC checked first (two kinds of access control).
- [SELinux Notebook, The LSM Module](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/lsm_selinux.md): AppArmor as pathname-based MAC that needs no file labeling (AppArmor and SELinux).
- [Linux kernel documentation, Linux Security Module usage](https://docs.kernel.org/admin-guide/LSM/index.html) and [AppArmor](https://docs.kernel.org/admin-guide/LSM/apparmor.html): the LSM framework, its modules, and AppArmor's per-task profiles (AppArmor and SELinux).
- [Debian wiki, AppArmor/HowToUse](https://wiki.debian.org/AppArmor/HowToUse): AppArmor on by default since Debian 10, profiles in `/etc/apparmor.d`, complain and enforce modes (AppArmor and SELinux, Introduction).
- [apparmor.d(5)](https://manpages.debian.org/trixie/apparmor/apparmor.d.5.en.html): profiles grant rights to given programs and attach to an executable's path (AppArmor and SELinux).
- [Ubuntu Server documentation, AppArmor](https://ubuntu.com/server/docs/how-to/security/apparmor/): AppArmor loaded by default on Ubuntu (AppArmor and SELinux, Introduction).
- [selinux(8)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man8/selinux.8): enforcing and permissive modes (AppArmor and SELinux).
- [Debian 13 release notes, chapter 4](https://www.debian.org/releases/trixie/release-notes/upgrading.en.html): the `trixie-security` entry in `debian.sources` (keeping up to date).
- [apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html): APT's signature check of the archive's package lists (keeping up to date).
- [Debian security information](https://www.debian.org/security/): DSAs, the `debian-security-announce` list, DLAs, and the recommendation to install `unattended-upgrades` (keeping up to date, Introduction).
- [Debian security FAQ](https://www.debian.org/security/faq): backported fixes, three years of security support, CVE identifiers, the Security Tracker and `apt-get changelog` (keeping up to date).
- [Debian wiki, LTS](https://wiki.debian.org/LTS): at least five years per release, LTS taking over from the security team, the Debian 13 LTS dates (keeping up to date).
- [Debian wiki, UnattendedUpgrades](https://wiki.debian.org/UnattendedUpgrades): security updates by default, `dpkg-reconfigure unattended-upgrades`, the log files, `needrestart` (keeping up to date).
- [Red Hat EX200 RHCSA exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam): RHEL 10, "Manage security" items that include SELinux (AppArmor and SELinux, Introduction).
- [Capabilities in Debian 13, capabilities(7)](https://manpages.debian.org/trixie/manpages/capabilities.7.en.html): root's power divided since Linux 2.2, and the warning about the system administration capability (least privilege).
- [Trusted Computer System Evaluation Criteria (the Orange Book), section 6.1, The Reference Monitor Concept](https://www.kernel.org/pub/linux/libs/security/Orange-Linux/refs/Orange/OrangeI-II-6.html), mirror at kernel.org: the October 1972 Anderson report for the Air Force, and the three requirements of the reference monitor (two kinds of access control, Introduction).
- [Looking Back at the Bell-La Padula Model](https://www.acsac.org/2005/papers/Bell.pdf), David Elliott Bell, ACSAC 2005: work at MITRE from 1972 to 1975, time-sharing and security levels, and the property that stops copying downward (two kinds of access control).
- [Linux Security Modules: General Security Support for the Linux Kernel](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf), Chris Wright, Crispin Cowan, James Morris, Stephen Smalley and Greg Kroah-Hartman, USENIX Security Symposium, 2002: why a framework, Torvalds's conditions, and why the extra check comes after the existing ones (two kinds of access control).
- [CVE Program, Frequently Asked Questions](https://www.cve.org/ResourcesSupport/FAQs): CVE created in 1999, and the purpose of a common identifier (keeping up to date).
