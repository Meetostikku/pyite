# Securing a Linux host

## Before you start

- `users-primer`: how Linux uses accounts, groups, and file permissions to decide who may read, change, or run each file.

## What hardening means

A server on a network sits in reach of strangers. Keeping it safe is called **hardening**. You don't harden a server by adding one big lock; you reduce what can go wrong at every layer.

Hardening rests on four plain ideas:

- **Shrink the target:** close every door nobody uses.
- **Limit each account:** give every person and program only what its job needs.
- **Enforce system rules:** add limits that even a file's owner or root cannot override.
- **Stay patched:** install security fixes quickly, and restart running services so they use them.

This lesson explains each idea in plain English, with nothing to run. The labs in this module then put them to work on `srv1`, a Debian server, and `ws1`, a workstation next to it.

Here is where this lesson sits in the module:

```mermaid
flowchart TD
  U["users-primer<br/>(26-linux-users, done)"] --> P["hardening-primer<br/>(this lesson)"]
  P --> S["hardening-ssh<br/>keys, the server, tunnels"]
  S --> C["hardening-crypto<br/>certificates, GnuPG"]
  P --> M["hardening-mac<br/>AppArmor"]
  M --> R["hardening-reading-selinux<br/>(reading)"]
  S --> T["hardening-troubleshooting"]
```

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

The cheapest defence is to close doors nobody uses. A port that isn't open can't be attacked. A package that isn't installed can't have a flaw that matters.

OWASP advises turning off features and interfaces you do not use. The Linux Professional Institute (LPI) says the same thing in LPIC-1 objective 110.2: turn off network services not in use.

In practice, ask one question for each opening: "who needs this, and from where?"

- A database used only by a web server on the same host should not listen on the network at all.
- An administrator's login is needed, but only with a key, not a password (series `hardening-ssh`).
- A test service someone installed months ago and forgot should be removed.

```show
title: "Closing the doors nobody uses"
text: "Step through an audit of srv1's openings: each one is checked against the question 'who needs this, and from where?' Each line is a way in."
simplifies: "Four openings stand for many; firewalls, which can also hide a port from part of the network, are left out."
stage:
  nodes:
    net: {at: [60, 140], icon: "🌐", label: "the network"}
    ssh: {at: [330, 30], icon: "🚪", label: "SSH, port 22"}
    web: {at: [330, 110], icon: "🚪", label: "web server"}
    db: {at: [330, 190], icon: "🚪", label: "database"}
    old: {at: [330, 270], icon: "🚪", label: "old test service"}
    srv1: {at: [580, 150], kind: server, label: "srv1"}
  links:
    - net-ssh
    - net-web
    - net-db
    - net-old
    - ssh-srv1
    - web-srv1
    - db-srv1
    - old-srv1
tables:
  "the audit":
    columns: [opening, needed by, decision]
    rows: []
simulate:
  - caption: "Four programs listen on srv1, and anyone who can reach its address can knock on all four. Each opening is part of srv1's attack surface: a place where a bug could let someone in."
    send: [{from: net, to: ssh, label: "knock", color: "#e8590c"}, {from: net, to: web, label: "knock", color: "#e8590c", at: 0.2}, {from: net, to: db, label: "knock", color: "#e8590c", at: 0.4}, {from: net, to: old, label: "knock", color: "#e8590c", at: 0.6}]
  - caption: "SSH is how administrators work on srv1. It stays, but only with keys, never passwords."
    ports: {ssh:net: {text: "keys only", tone: ok}}
    tables: {"the audit": {set: [["SSH", "administrators", "keep, harden"]]}}
  - caption: "The web server is the reason srv1 exists. It stays, running as its own account."
    ports: {web:net: {text: "keep", tone: ok}}
    tables: {"the audit": {set: [["web", "everyone", "keep"]]}}
  - caption: "Only the web server, on srv1 itself, uses the database. It stops listening on the network and answers only local requests, so its way in from the network is gone."
    links: {db:net: down}
    ports: {db:net: {text: "local only", tone: warn}}
    tables: {"the audit": {set: [["database", "web server, same host", "local only"]]}}
  - caption: "Nobody remembers the old test service. It is removed: a door that doesn't exist can't be forced."
    links: {old:net: down, old:srv1: down}
    ports: {old:net: {text: "removed", tone: bad}}
    tables: {"the audit": {set: [["old test", "nobody", "remove"]]}}
  - caption: "Four ways in became two, and both are ones srv1 really needs. A bug in the database or the old service can no longer be reached from the network. Lab hardening-ssh-server hardens the SSH door that stays."
```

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

Hardening applies least privilege everywhere:

- **People.** Administrators log in as themselves and use `sudo` only for commands that need root. Every privileged action is logged under their own name (lab `users-accounts-sudo`), and nobody logs in as root over the network (lab `hardening-ssh-server`).
- **Services.** Each service runs as its own account, writes only its own data, and listens only where it must.
- **Files.** Secrets such as private keys are readable only by their owner. OpenSSH even refuses to use a private key that other accounts can read (series `hardening-ssh`).
- **Keys and certificates.** A key made for one job is used for that job alone. If it leaks, the damage stays small (series `hardening-crypto`).

### Layers, not one wall

No single defence is perfect. A password can leak, a program can have a bug, or an administrator can make a mistake.

Hardening therefore stacks independent layers. Every layer must fail before an attacker gets far. This approach is called **defence in depth**. The picture below follows one attack through three layers.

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
    why: "Defence in depth: the account limits what the web server may touch only as far as every file's owner set the switches right. A profile set by the administrator still holds when one of them didn't."
  - text: "Nothing: running as its own account already blocks everything the web server shouldn't read"
    why: "It blocks only what the files' permissions block. Any file readable by others, by mistake or by default, is readable by www-data too."
  - text: "Profiles are needed only for services that run as root"
    why: "A profile limits a process whatever account it runs as, and it is just as useful for an ordinary account, whose reach depends on every other file's permissions."
```

## Two kinds of access control

### Discretionary: the owner decides

Everything you met in `26-linux-users`—owners, groups, the nine permission switches, and access control lists—is **discretionary access control (DAC)**. "Discretionary" means the file's owner decides. Whoever owns a file may change its permissions and share it with anyone.

That flexibility is also a weakness. A user who runs `chmod 666` on a file—setting read and write permission for the owner, the group, and everyone else—opens it to the whole host, and no rule stops them. A program running as that user—or an attacker who hijacked it—can do the same. Worse, root skips the DAC check altogether, so DAC puts no limit on a process running as root.

### Mandatory: the system decides

**Mandatory access control (MAC)** adds rules that a file's owner cannot change. The administrator writes a system-wide **policy**, and the kernel enforces it.

The SELinux Notebook puts the difference plainly: under MAC, a subject (a running process, and the user behind it) cannot bypass the policy, while DAC lets users make their own decisions. A MAC policy can say "the web server may read files under the website folder and nothing else." That rule holds even if the web server runs as root, and even if someone made another file world-readable.

DAC and MAC do not replace each other; they stack. The kernel checks DAC first. Only if DAC says yes does it check the MAC policy, as the SELinux Notebook describes for SELinux. Access goes ahead only when both say yes.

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

Two details of Debian's security model often surprise newcomers:

- **Version numbers don't jump.** Debian does not replace a program in a stable release with a brand-new version from the original authors (upstream). Instead, its security team **backports** the fix—copying just the security patch into the version that shipped with the release—so updates don't break existing setups. A scanner that checks only upstream version numbers may falsely flag a patched Debian package. Check the Debian Security Tracker, or run `apt-get changelog <package>` (which prints the Debian change log for that package) to see the entry announcing the CVE fix.
- **Support has an end date.** Debian's security team supports each stable release for three years. After that, the Debian Long Term Support (LTS) team takes over, extending support to at least five years. Debian 13 was released on 9 August 2025, and its LTS period is planned to run until 30 June 2030. After that date, the server receives no more fixes and must be upgraded to a newer release.

### Hearing about fixes

Every security update comes with a public notice. For a stable release, it is a **Debian Security Advisory (DSA)** posted to the `debian-security-announce` mailing list, naming the package and the CVEs fixed. Releases in their LTS years receive a **Debian LTS Advisory (DLA)** instead. Administrators subscribe to the list or watch the advisories page so they know when an urgent fix arrives.

### Installing them without waiting for a person

Reading every advisory and running `apt upgrade` by hand works on one server, not forty. Debian's security page recommends the `unattended-upgrades` package. By default, it installs security updates automatically without pulling in new features. You switch it on by running `dpkg-reconfigure unattended-upgrades` (which re-runs the package's setup prompts and writes the enable flag). Once enabled, it records what it installed in `/var/log/unattended-upgrades/` and `/var/log/dpkg.log`. The lab image leaves it out because lab containers have no internet access.

### A fix on disk isn't a fix in memory

There is one important catch. Updating a shared library—a code file that several programs load into memory when they start—replaces the file on disk, but programs already running keep the old copy they loaded at start-up. Until you restart those programs, the flaw remains active in memory.

The Debian wiki recommends `needrestart`, a tool that lists running services still holding old libraries. The Linux kernel itself loads at boot, so a kernel security fix only takes effect after a reboot.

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

   The Debian security team backports each fix to the version that shipped with the release, so that a security update doesn't also bring new features or changed behaviour.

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
- [Saltzer and Schroeder, The Protection of Information in Computer Systems](https://www.cs.virginia.edu/~evans/cs551/saltzer/): the principle of least privilege (least privilege).
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): UID 0 bypassing the kernel's permission checks (least privilege, DAC).
- [ssh(1)](https://man.openbsd.org/ssh.1): ssh ignores a private key file that others can access (least privilege).
- [shadow(5)](https://man7.org/linux/man-pages/man5/shadow.5.html): who may read `/etc/shadow` (least privilege).
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html): the owner, group and others check (DAC).
- [SELinux Notebook, Mandatory Access Control](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/mac.md): MAC against DAC, subjects can't bypass the policy, DAC checked first (two kinds of access control).
- [SELinux Notebook, The LSM Module](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/lsm_selinux.md): AppArmor as pathname-based MAC that needs no file labelling (AppArmor and SELinux).
- [Linux kernel documentation, Linux Security Module usage](https://docs.kernel.org/admin-guide/LSM/index.html) and [AppArmor](https://docs.kernel.org/admin-guide/LSM/apparmor.html): the LSM framework, its modules, and AppArmor's per-task profiles (AppArmor and SELinux).
- [Debian wiki, AppArmor/HowToUse](https://wiki.debian.org/AppArmor/HowToUse): AppArmor on by default since Debian 10, profiles in `/etc/apparmor.d`, complain and enforce modes (AppArmor and SELinux).
- [apparmor.d(5)](https://manpages.debian.org/trixie/apparmor/apparmor.d.5.en.html): profiles grant rights to given programs and attach to an executable's path (AppArmor and SELinux).
- [Ubuntu Server documentation, AppArmor](https://ubuntu.com/server/docs/how-to/security/apparmor/): AppArmor loaded by default on Ubuntu (AppArmor and SELinux).
- [selinux(8)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man8/selinux.8): enforcing and permissive modes (AppArmor and SELinux).
- [Debian 13 release notes, chapter 4](https://www.debian.org/releases/trixie/release-notes/upgrading.en.html): the `trixie-security` entry in `debian.sources` (keeping up to date).
- [apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html): APT's signature check of the archive's package lists (keeping up to date).
- [Debian security information](https://www.debian.org/security/): DSAs, the `debian-security-announce` list, DLAs, and the recommendation to install `unattended-upgrades` (keeping up to date).
- [Debian security FAQ](https://www.debian.org/security/faq): backported fixes, three years of security support, CVE identifiers, the Security Tracker and `apt-get changelog` (keeping up to date).
- [Debian wiki, LTS](https://wiki.debian.org/LTS): at least five years per release, LTS taking over from the security team, the Debian 13 LTS dates (keeping up to date).
- [Debian wiki, UnattendedUpgrades](https://wiki.debian.org/UnattendedUpgrades): security updates by default, `dpkg-reconfigure unattended-upgrades`, the log files, `needrestart` (keeping up to date).
- [Red Hat EX200 RHCSA exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam): RHEL 10, "Manage security" items that include SELinux (AppArmor and SELinux).
