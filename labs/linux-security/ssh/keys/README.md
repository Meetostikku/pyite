# Keys, known_hosts and the agent

## Introduction

**What SSH is, and the problem it solves.** Secure Shell (SSH) gives you a command line on another computer across a network that anyone might be listening to. Everything you type and everything the other computer prints travels encrypted. It replaced `telnet` and `rlogin`, which sent every keystroke, passwords included, as plain text.

**Where it came from.** Tatu Ylönen wrote the first version in the spring of 1995 ([The story of the SSH port is 22](https://www.ssh.com/academy/ssh/port)). He was then at Helsinki University of Technology in Finland, and what prompted him was a password "sniffer" attack he discovered in the university's network. By his own account, he wrote the program to protect data as it moved across that network ([Ylönen, "The new skeleton key", trade magazine, archived](https://web.archive.org/web/20170820162632/https://www.scmagazineuk.com/the-new-skeleton-key-changing-the-locks-in-your-network-environment/article/545848/)). A sniffer reads whatever crosses the network, so passwords sent in the clear could be read. He published it that July.

Ylönen wanted one program to replace both telnet (port 23) and the File Transfer Protocol (FTP, port 21), and the number between them was free. He asked for it by email on July 10, 1995, two days before he announced the software ([The story of the SSH port is 22](https://www.ssh.com/academy/ssh/port)).

Ylönen's 1996 paper describes a network you can't rely on at all: people can record your traffic, take over a connection you already have, or send you to the wrong machine by lying about names and routes.

His conclusion was that the protocols above the Internet Protocol (IP) can't be trusted to be more reliable than the network below them, so security has to be built in at the application level ([Ylönen, 1996, §1](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/index.html)). That is why this lab begins by asking who is on the other end, before it asks who Alice is.

OpenSSH exists because of a license; `shell-primer` tells how OpenBSD developers freed the code in 1999. They built on an old release of Ylönen's program that Björn Grönvall had already begun to repair ([OpenSSH project history](https://www.openssh.com/history.html)).

**Where it's used today.** OpenSSH is part of the base system of OpenBSD, FreeBSD, macOS, Juniper's Junos, Microsoft Windows and every Linux distribution, by the project's own list ([OpenSSH users](https://www.openssh.com/users.html)). The same keys reach more than servers: GitHub, for one, lets you connect with an SSH key instead of typing a user name and token, and sign commits with one ([GitHub Docs, About SSH](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/about-ssh)).

**Where this lab fits.** This is lab 1 of the series `hardening-ssh`, in the module that `hardening-primer` opens. Here Alice trades her password for a key and learns to check the server's identity. `hardening-ssh-server` then turns passwords off on `srv1`, `hardening-ssh-fail2ban` bans addresses that keep failing, and `hardening-ssh-transfer-tunnels` ("lab 4" in the text) copies files and forwards ports over the same connection.

## Before you start

- `hardening-primer`: attack surface and least privilege.
- `basics-linux-network-commands`: `ip`, `ping` and `ss`.
- `users-accounts-sudo`: `su -` and why root's power should be handed out carefully.
- **File permissions**: owner, group and others, and what a mode such as 600 allows.

## Scenario

Alice works at `ws1` and logs in to `srv1`, the office server, over SSH. Today she types a password every time. The office wants two changes. First, she should use a key instead of a password. Second, each time she connects, she should know that the machine answering really is `srv1`.

In this lab you make Alice's first connection and check the server's identity. Then you give her a key pair, install the public half on `srv1`, and let an agent type her passphrase for her.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `ws1` | Linux (Debian 13, systemd) | Alice's workstation, the SSH client | `eth1` `192.168.1.20/24` |
| `sw1` | Linux bridge | the office switch | — |
| `srv1` | Linux (Debian 13, systemd) | the office server | `eth1` `192.168.1.10/24` |
| `bast1` | Linux (Debian 13, systemd) | a jump host between the office and the back local area network (LAN) (lab 4) | `eth1` `192.168.1.30/24`, `eth2` `10.0.2.1/24` |
| `db1` | Linux (Debian 13, systemd) | the database server on the back LAN (lab 4) | `eth1` `10.0.2.10/24` |

Every terminal you open from the topology starts as `root`. On `ws1`, become Alice with `su - alice` before each Part, so that the keys and settings you make are hers. Alice's password on the servers is `tulip-meadow-42`.

**What's real here.** The machines are containers: small Linux systems that share one virtual machine. The SSH parts are not simulated. `ssh` and `sshd` are the OpenSSH that Debian 13 ships, and every prompt, file and log line you meet is what a real server shows. Three things stand in for real life:

- **The out-of-band check.** In an office you'd get `srv1`'s fingerprint from its administrator. Here you read it on `srv1`'s own terminal, which the lab network can't tamper with.
- **Shared secrets.** Alice's password and her key's passphrase are printed in this workbook so that the checks and **Start solved** can use them. Real ones are known to their owner alone.
- **The cards.** The animated cards are drawings, not captures. They slow down steps that take a few milliseconds on the real connection.

## Concepts for this lab

### What SSH is

You run a program called `ssh`, the **client**. On the server, a program called `sshd` (the SSH daemon, a program that runs in the background) listens for connections. It starts a session for each user who proves who they are. This lab uses OpenSSH. The primer (`hardening-primer`) explains why remote access is the one door every server keeps open.

The protocol is defined in a family of Request for Comments (RFC) documents. RFC 4251 splits it into three layers, one on top of the other. All three run inside one Transmission Control Protocol (TCP) connection to port 22:

| Layer | Question it answers | RFC | Part of this lab |
|---|---|---|---|
| transport | Is this the right server, and can nobody read or change what we send? | 4253 | Part 1 |
| user authentication | Who is the user, and may they log in? | 4252 | Parts 2–4 |
| connection | What runs inside: a shell, a file copy, a forwarded port? | 4254 | lab 4 |

The order of the layers is worth a moment. The user authentication layer takes for granted that the layer below has already identified the server and encrypted the connection. If that is wrong, a user can hand a name and password to an impostor ([RFC 4251 §9.4.1](https://www.rfc-editor.org/rfc/rfc4251.html#section-9.4.1)). So a mistake in Part 1 can't be repaired by doing Parts 2 to 4 well, at least not for a password.

Layers also let the parts change separately. The two sides negotiate their algorithms at the start, so that one that turns out to be broken can be replaced without a new base protocol ([RFC 4251 §4.4](https://www.rfc-editor.org/rfc/rfc4251.html#section-4.4)). That has happened: OpenSSH stopped accepting Rivest-Shamir-Adleman (RSA) signatures made with the old Secure Hash Algorithm 1 (SHA-1) by default in version 8.8, because SHA-1 is broken ([OpenSSH 8.8 release notes](https://www.openssh.com/txt/release-8.8)).

### Key pairs and signatures

SSH proves identities with **public-key cryptography**. A **key pair** is two linked numbers: a **private key** and a **public key**.

The owner uses the private key to **sign** a piece of data. Anyone with the public key can check that signature. Nobody can make a valid signature without the private key.

Think of a wax seal. Everyone in town knows what your seal looks like (the public key), but only you own the ring that makes it (the private key). Where the picture stops: a real seal can be copied, but a signature can't be forged without the private key, and each signature fits only the data it was made over.

So the public half can be copied anywhere, and the private half never leaves its owner.

Compare that with a shared secret such as a password. To check a password, the other side has to be shown it, so everyone who can check it can also use it. A signature separates the two: being able to check doesn't let you sign. The cost is that you now have a file to look after, and Parts 2 and 4 are about looking after it.

### Two kinds of key

SSH uses key pairs twice, for two different questions:

- **The host key** proves the *server* is who it claims. Every server has its own key pair in `/etc/ssh/ssh_host_*_key`, made once when it is set up. The client keeps the public halves of servers it trusts in `~/.ssh/known_hosts`.
- **The user key** proves *you* are who you claim. You make a key pair on your own computer. The public half goes into `~/.ssh/authorized_keys` on every server you may log in to.

Part 1 is about the host key. Parts 2 to 4 are about Alice's user key.

### Fingerprints

A public key is hundreds of characters long, too long for a person to compare. A **fingerprint** is a short summary of it. The same key always gives the same fingerprint, and a different key gives a different one.

OpenSSH writes it as `SHA256:` followed by the key's Secure Hash Algorithm 256 (SHA-256) hash, in base64 (letters, digits, `+` and `/`). Comparing two fingerprints is how a person compares two keys.

The hash name in front is there because the hash has changed once already. Until version 6.8, in 2015, OpenSSH showed a Message Digest 5 (MD5) hash in hexadecimal by default. That release moved to SHA-256 in base64, and began to print the name of the hash ([OpenSSH 6.8 release notes](https://www.openssh.com/txt/release-6.8)). If an old document gives a fingerprint as pairs of hexadecimal digits, it isn't a mismatch. It is a different summary, and you need the same kind to compare.

## Part 1 — Is this really srv1?

### The idea

Your password is only as safe as the machine you type it into. Suppose someone on the network answers in `srv1`'s place. Your connection is still encrypted, but it is encrypted to *them*, and you hand them your password.

The transport layer stops this with the host key. At the start of every connection, the two sides agree on fresh keys to encrypt it: the **key exchange**. During it, the server signs a value unique to this connection with its private host key. The client checks the signature against the public key it expects for that server's name (RFC 4253 §8). An impostor doesn't have `srv1`'s private key, so it can't make that signature.

Why not simply have the server send its public key? Because the key is public: an impostor can send it too. Only the signature shows that whoever answered holds the private half.

<details class="deeper"><summary>Going deeper: what exactly the server signs</summary>

The two sides first agree on a shared secret. The standard describes a method called Diffie-Hellman, in which neither side can decide the result alone. (By default, OpenSSH 10.0 uses a newer method, meant to hold up against quantum computers too ([release notes](https://www.openssh.com/txt/release-10.0)).) On its own, that method doesn't tell you who you agreed the secret with. SSH closes the gap with the signature.

The server signs a hash, called the exchange hash. Into it go both sides' version strings, both lists of proposed algorithms, the host key, the values exchanged, and the shared secret itself ([RFC 4253 §8](https://www.rfc-editor.org/rfc/rfc4253.html#section-8)). Each side computes it from what it saw. If somebody in the middle had shortened a list of algorithms, or run a separate exchange with each side, the hashes would differ and the signature wouldn't fit.

The hash from the first exchange has a second job. It becomes the session identifier, a name for this one connection that stays the same even when the keys are changed later ([RFC 4253 §7.2](https://www.rfc-editor.org/rfc/rfc4253.html#section-7.2)). You meet it again in Part 3.

The exchange protects the past as well. The secret isn't sent and can be forgotten afterwards, so a host key stolen next year doesn't open a connection recorded today ([RFC 4251 §9.3.7](https://www.rfc-editor.org/rfc/rfc4251.html#section-9.3.7)).

</details>

### How the client decides

The first time, the client has no key to compare with. So OpenSSH shows you the server's fingerprint and asks. This is called **trust on first use**. You must check the fingerprint some other way the first time, and after that the client checks it for you.

The designers knew this was a compromise. In 1996 there was no public system for vouching for host keys, and Ylönen wrote that accepting an unknown key and remembering it was what made SSH usable in practice ([Ylönen, 1996, §3](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/index.html)). Ten years later the standard gave the reasoning in full: security that people don't use improves nothing, so ease of use was allowed to cost some protection ([RFC 4251 §4.1](https://www.rfc-editor.org/rfc/rfc4251.html#section-4.1)).

So know what you get if you type yes without looking. Someone who only listens still learns nothing. Someone who can answer in the server's place, at that one moment, can sit in the middle from then on. The same section of the standard says connections like this shouldn't normally be allowed by default. OpenSSH's default is to stop and ask you.

`ssh` looks the name up in `~/.ssh/known_hosts` and then in `/etc/ssh/ssh_known_hosts` (ssh(1)):

| What it finds | What it does |
|---|---|
| no entry | prints the fingerprint and asks `yes/no/[fingerprint]` |
| a matching key | continues silently |
| a different key | prints `REMOTE HOST IDENTIFICATION HAS CHANGED!` and refuses to connect |

The `StrictHostKeyChecking` setting in ssh_config(5) changes the first row:

- `ask`, the default, asks;
- `yes` refuses unknown hosts;
- `accept-new` adds them without asking, but still refuses changed ones.

Notice that the last row of the table has no softer version among these three. An unknown key is ordinary, because every server is new once. A changed key means that something you had already relied on is different now, and the software can't tell a rebuilt server from an impostor. The price is false alarms: a server that was honestly reinstalled looks exactly like an attack until a person checks.

### See it

The fingerprint you compare with must come from somewhere the network can't touch. In an office that is the administrator; in this lab it is `srv1`'s own terminal. Open a terminal on `srv1` and print the fingerprint of its Ed25519 host key (Ed25519 is the type of key; Part 2 says more):

```bash on:srv1
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

| Part of the command | Meaning (ssh-keygen(1)) |
|---|---|
| `-l` | show the fingerprint of a key, instead of making a new one |
| `-f /etc/ssh/ssh_host_ed25519_key.pub` | the key file to read: the public half of `srv1`'s Ed25519 host key |

```text
256 SHA256:FwDZ+Hvrr0bulK2H+gsT5ygfs8qeU0BDmGOS6oq3mzI root@srv1 (ED25519)
```

| Field | Meaning |
|---|---|
| `256` | the key's size in bits |
| `SHA256:FwDZ…` | the fingerprint, the part you compare |
| `root@srv1` | a comment, written when the key was made, that only helps people tell keys apart |
| `(ED25519)` | the key type |

`srv1` made its host keys when the lab started. So your fingerprint is different from this one, and from every other learner's.

```show
title: "The first connection to srv1"
text: "Step through Task 1: srv1's fingerprint read on its own terminal, alice's first ssh, and what ssh saved."
simplifies: "Output printed in this lab's README; the known_hosts line is cut (…), and the extra RSA and ECDSA host keys it also saved are left out."
scene: {type: terminal, host: "srv1, then alice@ws1", prompt: "$", from: "hardening-ssh-keys Task 1 on srv1 and ws1 (printed in this README)"}
simulate:
  - caption: "First, on srv1's own terminal, a channel the network can't touch: the fingerprint of its Ed25519 host key. Keep it at hand."
    run:
      cmd: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
      out: "256 SHA256:FwDZ+Hvrr0bulK2H+gsT5ygfs8qeU0BDmGOS6oq3mzI root@srv1 (ED25519)"
      hl: {"SHA256:FwDZ+Hvrr0bulK2H+gsT5ygfs8qeU0BDmGOS6oq3mzI": info}
  - caption: "alice connects from ws1. known_hosts has no entry for srv1, so ssh stops before any password and shows the fingerprint of the key srv1 sent."
    run:
      cmd: ssh alice@srv1
      out: |
        The authenticity of host 'srv1 (192.168.1.10)' can't be established.
        ED25519 key fingerprint is SHA256:FwDZ+Hvrr0bulK2H+gsT5ygfs8qeU0BDmGOS6oq3mzI.
        This key is not known by any other names.
        Are you sure you want to continue connecting (yes/no/[fingerprint])?
      hl: {"can't be established": warn, "SHA256:FwDZ+Hvrr0bulK2H+gsT5ygfs8qeU0BDmGOS6oq3mzI": info}
  - caption: "The two fingerprints match, so alice types yes. ssh saves the key, and only now does user authentication start: the password prompt."
    run:
      cmd: "yes"
      out: |
        Warning: Permanently added 'srv1' (ED25519) to the list of known hosts.
        alice@srv1's password:
      hl: {"Permanently added": ok, "password:": info}
  - caption: "What ssh wrote: the name is a hash, not srv1 in plain text (HashKnownHosts yes), then the key type and the key. ssh-keygen -F hashes srv1 the same way to find it."
    run:
      cmd: ssh-keygen -F srv1
      out: |
        # Host srv1 found: line 1
        |1|wjRS9EpZyV3q8l8cr9L1J5oQfJ4=|u1KhkH6UWCOStA8jfhlsqr4+oOQ= ssh-ed25519 AAAAC3NzaC1lZDI1NTE5…
      hl: {"|1|wjRS9EpZyV3q8l8cr9L1J5oQfJ4=|u1KhkH6UWCOStA8jfhlsqr4+oOQ=": info, "ssh-ed25519": ok}
```

**Predict.** After you type `yes` once, what will `ssh` say about the host key the second time you connect?

**Task 1.** On `ws1`, become Alice and connect to `srv1`. Compare the fingerprint `ssh` shows with the one from `srv1`'s terminal, and type `yes` only if they match. Log in with Alice's password, run `hostname`, and leave with `exit`. Then connect again:

```bash on:ws1
su - alice
ssh alice@srv1
```

```bash on:ws1
hostname
exit
ssh alice@srv1 hostname
```

| Command | Meaning |
|---|---|
| `su - alice` | become the user `alice`, with her home directory and settings |
| `ssh alice@srv1` | log in to `srv1` as the user `alice` (`user@host`) and open a shell there (ssh(1)) |
| `hostname` | print the name of the machine you are on: proof you are on `srv1` |
| `exit` | close the shell on `srv1` and return to `ws1` |
| `ssh alice@srv1 hostname` | log in, run just `hostname` on `srv1`, print its answer and come back |

### What happened

The first time, `ssh` stopped before asking for any password:

```text
The authenticity of host 'srv1 (192.168.1.10)' can't be established.
ED25519 key fingerprint is SHA256:FwDZ+Hvrr0bulK2H+gsT5ygfs8qeU0BDmGOS6oq3mzI.
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
Warning: Permanently added 'srv1' (ED25519) to the list of known hosts.
alice@srv1's password:
```

| Line | What it tells you |
|---|---|
| `The authenticity … can't be established` | no entry for `srv1` (`192.168.1.10`) in `known_hosts`, so `ssh` can't vouch for it |
| `ED25519 key fingerprint is …` | the fingerprint of the key `srv1` sent: compare it with `srv1`'s terminal |
| `This key is not known by any other names` | it hasn't seen this key under another host name either |
| `Are you sure …?` | it asks whether to go on |
| `Permanently added 'srv1'` | after `yes`, it saved the key in `known_hosts` |
| `alice@srv1's password:` | only now does user authentication start |

The second time, `ssh` found a matching key and went straight to the password. Your answer to the Predict: it said nothing about the host key at all. That silence is the check passing.

The prompt accepts a third answer besides yes and no. Since OpenSSH 8.0 you can paste the fingerprint you got from the administrator, and the client does the comparing ([OpenSSH 8.0 release notes](https://www.openssh.com/txt/release-8.0)). A person comparing 43 characters late on a Friday is likely to check the first few and the last few. A program checks them all.

Look at what `ssh` wrote:

```bash on:ws1
cat ~/.ssh/known_hosts
ssh-keygen -F srv1
```

`ssh-keygen -F srv1` finds the line for the host `srv1` in your `known_hosts` (ssh-keygen(1)).

```text
|1|wjRS9EpZyV3q8l8cr9L1J5oQfJ4=|u1KhkH6UWCOStA8jfhlsqr4+oOQ= ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJzY7+DMLYxVQJ/yA43qsKLwRyaqed5w6t76CBKbfcp+
|1|82CH78Tee8mytXGDlGvt5PzRrxQ=|+IxfW4Je6t3VEhaYOcrxyIfHqtc= ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDk4bQJ…
|1|KQUWgU5lCAmywZd9aGk0xl6X8cs=|ZQJRAhagmMKgClN89/eScOwjaMs= ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAI…
# Host srv1 found: line 1
|1|wjRS9EpZyV3q8l8cr9L1J5oQfJ4=|u1KhkH6UWCOStA8jfhlsqr4+oOQ= ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJzY7+DMLYxVQJ/yA43qsKLwRyaqed5w6t76CBKbfcp+
…
```

Each line has three fields: the server's name, the key type, and the public key itself.

**The name is hidden.** The first field (`|1|…|…`) is not `srv1` in plain text but a hash of it. Debian's `/etc/ssh/ssh_config` sets `HashKnownHosts yes`. Someone who steals the file learns which keys Alice trusts, but not the list of servers she uses. `ssh-keygen -F srv1` hashes the name you give it the same way and finds the line: `line 1`.

This has a cost, which is why it is a setting. You can't read the file yourself any more, and tools that complete host names from it may stop working. OpenSSH leaves it off by default, and Debian turns it on ([ssh_config(5) in Debian 13](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html)).

**There are three lines, not one.** `srv1` has two more host keys besides the Ed25519 one: an `ssh-rsa` and an `ecdsa-sha2-nistp256` key. Once Alice was logged in, `srv1` sent them too, and `ssh` added them. It trusted them because they arrived over a connection it had already checked with the Ed25519 key.

<details class="deeper"><summary>Going deeper: UpdateHostKeys, known_hosts.old and removing an entry</summary>

Adding the extra host keys is the `UpdateHostKeys` setting, on by default (ssh_config(5)). `known_hosts.old`, which you'll see in Part 2, is the copy `ssh` kept before that change.

The problem behind it is a server that wants to retire a key. With one remembered key per server, replacing it would show every user the alarming warning at once. Here the server announces its new key while the old one still proves who it is, clients record both, and the old one can go later. OpenSSH 6.8 introduced this ([release notes](https://www.openssh.com/txt/release-6.8)), and 8.5 turned it on by default to help clients move to better algorithms ([release notes](https://www.openssh.com/txt/release-8.5)).

To remove an entry after a server is rebuilt on purpose, `ssh-keygen -R srv1` deletes it. Never do that just because the changed-key warning appeared, until you know why the key changed.

</details>

```quiz
question: "Alice connects to srv1 and sees REMOTE HOST IDENTIFICATION HAS CHANGED. Nobody has rebuilt srv1. What should she do?"
choices:
  - text: "Stop, and ask the administrator for srv1's current fingerprint before connecting again"
    correct: true
    why: "Either srv1's key really changed or something else is answering in its place; only a fingerprint from outside the connection can tell which."
  - text: "Run ssh-keygen -R srv1 and connect again"
    why: "That deletes the evidence and accepts whatever answers next, which is exactly what an impostor needs."
  - text: "Type her password: the connection is encrypted anyway"
    why: "It is encrypted to whoever answered; if that isn't srv1, the encryption protects the impostor's copy of her password."
```

## Part 2 — A key pair of her own

### The idea

A password is a secret Alice sends to the server every time. So every server she logs in to sees it, and so does anyone who has broken into one of them.

Encryption doesn't help here, because it ends at the server. The standard says it plainly: if the server has been broken into, password login gives the attacker a valid name and password, while public key login assumes nothing about the server's security ([RFC 4251 §9.4.5](https://www.rfc-editor.org/rfc/rfc4251.html#section-9.4.5)). And people reuse passwords, so what is learned on one server may open the next.

A key pair works differently. She proves she has the private key by signing something, and the private key itself never crosses the network.

What you give up is that the risk moves to Alice's side. Key login assumes that her own computer hasn't been broken into ([RFC 4251 §9.4.4](https://www.rfc-editor.org/rfc/rfc4251.html#section-9.4.4)). One machine to protect is better than every server she visits, but it does need protecting.

### How ssh-keygen makes one

`ssh-keygen -t ed25519` makes an **Ed25519** key pair. Ed25519 is a modern type of signature key: the keys are short and signing is fast (RFC 8709 defines its use in SSH). It is already the default type in this OpenSSH, so `-t` only makes the choice plain.

It became the default in OpenSSH 9.5, in 2023. The release notes give a down-to-earth reason: the public keys are very convenient because they are small ([OpenSSH 9.5 release notes](https://www.openssh.com/txt/release-9.5)). You see that in Part 1's known hosts file and again in this Part's output. The Ed25519 key fits easily on one line, while the RSA key had to be cut short to print.

It writes two files (ssh-keygen(1)):

| File | Holds | Permissions |
|---|---|---|
| `~/.ssh/id_ed25519` | the private key, encrypted with the passphrase | `600`, only Alice |
| `~/.ssh/id_ed25519.pub` | the public key, one line of text | `644`, anyone may read |

The **passphrase** encrypts the private key file. Without one, anyone who copies the file (from a backup, or a stolen laptop) can log in as Alice. With one, the file is useless until someone types the passphrase.

The server can't help with this. Nothing in the login tells it whether the key file on the other end had a passphrase, and the standard admits that a passphrase isn't a policy anyone can enforce ([RFC 4251 §9.4.4](https://www.rfc-editor.org/rfc/rfc4251.html#section-9.4.4)). It is up to the person who makes the key.

A thief who has the file can guess passphrases at home, with no server to slow them down or lock them out. So OpenSSH turns the passphrase into an encryption key with a deliberately slow function, bcrypt, that is repeated for a number of rounds, 16 by default ([ssh-keygen(1) in Debian 13](https://manpages.debian.org/trixie/openssh-client/ssh-keygen.1.en.html)). You pay for that once per unlock. The thief pays for every guess. A short or common passphrase still falls quickly.

<details class="deeper"><summary>Going deeper: what kind of key Ed25519 is</summary>

Ed25519 is an elliptic-curve signature scheme. RFC 8709 defines how SSH carries its keys and signatures. Its public key is 256 bits, which is the `256` you saw in front of `srv1`'s fingerprint in Part 1.

It was designed by Daniel J. Bernstein, Niels Duif, Tanja Lange, Peter Schwabe and Bo-Yin Yang. Their page explains two choices that matter for a key you use every day ([Ed25519](https://ed25519.cr.yp.to/)):

- **No fresh random number per signature.** Randomness is needed when the key is made, but not when it signs. The authors point to the PlayStation 3 security collapse as the kind of failure this avoids.
- **No secret-dependent timing.** The software never picks a memory address or a branch based on secret data, so that watching the processor's cache or its timing gives nothing away.

They compare the strength to RSA with keys of about 3000 bits, yet a public key takes 32 bytes.

OpenSSH supported it first, in version 6.5 in January 2014, describing it as more secure than the Digital Signature Algorithm (DSA) and its elliptic-curve version ([OpenSSH 6.5 release notes](https://www.openssh.com/txt/release-6.5)). The standard came afterwards and says it describes what OpenSSH and others already did ([RFC 8709 §1](https://www.rfc-editor.org/rfc/rfc8709.html#section-1)).

</details>

```show
title: "What ssh-keygen writes"
text: "Step through alice's ~/.ssh folder on ws1 after Task 2, as ls -l listed it: two new files beside the two from Part 1."
simplifies: "Output printed in this lab's README; the passphrase's key derivation (bcrypt_pbkdf) and the randomart picture are left out."
scene:
  type: tree
  from: "hardening-ssh-keys Task 2: ls -l ~/.ssh on ws1 (printed in this README)"
  nodes:
    - {id: ssh, label: "/home/alice/.ssh"}
    - {id: kh, parent: ssh, label: "known_hosts"}
    - {id: kho, parent: ssh, label: "known_hosts.old"}
    - {id: priv, parent: ssh, label: "id_ed25519"}
    - {id: pub, parent: ssh, label: "id_ed25519.pub"}
simulate:
  - caption: "Before Task 2, ~/.ssh holds what ssh wrote in Part 1: known_hosts (978 bytes, the three host keys) and known_hosts.old, its copy from before the extra keys were added."
    mark: {kh: {text: "Part 1, 600", tone: muted}, kho: {text: "Part 1, 644", tone: muted}}
  - caption: "ssh-keygen -t ed25519 saves the private key, encrypted with the passphrase: 444 bytes, -rw-------, permission 600. Only alice may read it, and only the passphrase unlocks it."
    mark: {priv: {text: "600, alice only", tone: ok}}
  - caption: "Beside it, the public key: one 91-byte line, -rw-r--r--, 644. Its three fields are ssh-ed25519, the key in base64, and the comment alice@ws1."
    mark: {pub: {text: "644, anyone", tone: info}}
  - caption: "The key's fingerprint, SHA256:ICrS…, shows up again in srv1's log in Part 3. The private file stays on ws1; id_ed25519.pub is the half that goes into srv1's authorized_keys."
    mark: {priv: {text: "stays on ws1", tone: ok}, pub: {text: "goes to srv1", tone: ok}}
```

**Predict.** If someone copies `id_ed25519` but not the passphrase, what can they do with it?

**Task 2.** As Alice on `ws1`, make an Ed25519 key pair in the default place. When asked, type the passphrase `blue-kettle-lab` twice. (In real life you choose your own; this lab uses a fixed one so that **Start solved** and the next labs can unlock the key too.) Then look at what was made:

```bash on:ws1
ssh-keygen -t ed25519
ls -l ~/.ssh
cat ~/.ssh/id_ed25519.pub
```

| Command | Meaning |
|---|---|
| `ssh-keygen -t ed25519` | make a new key pair of type (`-t`) Ed25519; press Enter to accept the default file name |
| `ls -l ~/.ssh` | list the files in Alice's `.ssh` folder, with permissions, owner, size and time |
| `cat ~/.ssh/id_ed25519.pub` | print the public key |

### What happened

```text
Generating public/private ed25519 key pair.
Your identification has been saved in /home/alice/.ssh/id_ed25519
Your public key has been saved in /home/alice/.ssh/id_ed25519.pub
The key fingerprint is:
SHA256:ICrSFZQ37d++9lmk1/WqhnAPtovuQOjY13v+5i12UFM alice@ws1
The key's randomart image is:
+--[ED25519 256]--+
|   .o. .         |
|    ..o .       E|
|    o..o       . |
| . o o ..     o  |
|o o . . S. . . .o|
|.. + . .. = o  o+|
|  . o o .+ * .. =|
|     . . o+ O..= |
|       o=ooO=*=  |
+----[SHA256]-----+
total 16
-rw------- 1 alice alice 444 Dec 16 05:08 id_ed25519
-rw-r--r-- 1 alice alice  91 Dec 16 05:08 id_ed25519.pub
-rw------- 1 alice alice 978 Dec 16 05:07 known_hosts
-rw-r--r-- 1 alice alice 142 Dec 16 05:07 known_hosts.old
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBtalN4Usarr+B+kPMysao2KnIpLR3QR5TcoDFBiDHaZ alice@ws1
```

The output comes in three pieces, one per command.

**`ssh-keygen`.** It saved the private key ("your identification") and the public key, and printed the new key's fingerprint. Remember the start of it, `SHA256:ICrS…`: you'll meet it again in `srv1`'s log in Part 3. The randomart picture is the same fingerprint drawn as a pattern, for eyes that compare shapes better than letters.

Treat the picture as a hint. The manual says that a similar pattern only makes it likely that the key is the same, and isn't proof ([ssh(1) in Debian 13](https://manpages.debian.org/trixie/openssh-client/ssh.1.en.html)). To be sure, compare the fingerprint itself.

**`ls -l`.** The two new files sit in `~/.ssh`, which `ssh` made in Part 1 for `known_hosts`. Read the first column: `-rw-------` means only the owner, Alice, may read and write `id_ed25519`. That is permission `600`. `-rw-r--r--` lets everyone read the public key: `644`.

**`cat`.** The public line has three fields: the key type (`ssh-ed25519`), the key itself in base64, and the comment `alice@ws1`. As with host keys, the comment only helps people tell keys apart.

Now play the thief. Try to read the public key back out of the private file with an empty passphrase:

```bash on:ws1
ssh-keygen -y -P '' -f ~/.ssh/id_ed25519
```

| Part of the command | Meaning (ssh-keygen(1)) |
|---|---|
| `-y` | read a private key file and print its public key; this needs the private key unlocked |
| `-P ''` | the passphrase to try: here an empty one |
| `-f ~/.ssh/id_ed25519` | the private key file |

```text
Load key "/home/alice/.ssh/id_ed25519": incorrect passphrase supplied to decrypt private key
```

Without the passphrase, `ssh-keygen` can't decrypt the file. That is all a thief with a copy of the file gets, as long as the passphrase is a good one.

<details class="deeper"><summary>Going deeper: what is inside the private key file</summary>

Not everything in the file is encrypted. The format starts with a readable header: the name of the cipher, the name of the slow function with its salt and number of rounds, and the public key. Only the last piece, the private key with its comment, is encrypted ([OpenSSH private key format](https://raw.githubusercontent.com/openssh/openssh-portable/V_10_0_P1/PROTOCOL.key)). A thief can therefore learn which public key the file belongs to, but can't sign with it.

The format also answers a practical question: how does the program know that a passphrase is wrong? Before encrypting, it writes the same random number twice. After decrypting, it looks whether the two still match. With a wrong passphrase they come out as different nonsense, and you get the error above.

OpenSSH had used another project's file format until then. It introduced its own in version 6.5 for Ed25519 keys, and made it the default for every type in 7.8, because it resists offline guessing much better ([OpenSSH 7.8 release notes](https://www.openssh.com/txt/release-7.8)).

</details>

```quiz
question: "Which file does Alice copy to srv1 so it will accept her key?"
choices:
  - text: "id_ed25519.pub, the public key"
    correct: true
    why: "The server only needs to check signatures, and the public key is enough for that."
  - text: "id_ed25519, the private key"
    why: "The private key must never leave ws1; anyone who has it can sign as Alice."
  - text: "Both, so the server can check either one"
    why: "The server never needs the private key, and every copy of it is a risk."
```

## Part 3 — authorized_keys on srv1

### The idea

`srv1` lets Alice in with a key if her public key is in `~alice/.ssh/authorized_keys` there, one key per line (sshd(8)).

This is about the simplest design there could be. The list is a text file in Alice's own home directory, so she can add a key herself without asking an administrator, and it grants access to her account only. The other side of that freedom is that nobody has the whole picture. No central list says which keys open which servers, and the Security lens comes back to what that means.

To prove she holds the matching private key, her client signs the **session identifier**. That is a value both sides worked out during this connection's key exchange, and it is different every connection. So a signature someone recorded yesterday is useless today.

The signature covers more than the identifier. It also includes the user name, the service asked for and the public key ([RFC 4252 §7](https://www.rfc-editor.org/rfc/rfc4252.html#section-7)). So a signature given to one server can't be passed on to another, where the identifier is different, or reused for another account.

### How publickey authentication runs

RFC 4252 §7 has the client ask first, then sign:

1. The client sends the public key alone: "would you accept this one?"
2. `sshd` looks for it in `authorized_keys`. If it's there, it answers "yes, that one" (`SSH_MSG_USERAUTH_PK_OK`).
3. The client unlocks the private key (this is when the passphrase is asked) and sends a signature.
4. `sshd` checks the signature with the public key and lets Alice in.

Why ask first, when the client could send the signature straight away? The standard gives two reasons. Signing takes some computing, and a stored key often needs a person to type a passphrase before it can sign ([RFC 4252 §7](https://www.rfc-editor.org/rfc/rfc4252.html#section-7)). Imagine Alice with three keys. Without the question, she could type three passphrases only to learn that the server wanted the third key. With it, she is asked once, for the key that will work. The client is allowed to skip the question, since the server checks everything again anyway.

**Why a correct key sometimes "doesn't work".** `sshd` refuses key files that others could tamper with. With its default `StrictModes yes`, it ignores `authorized_keys` if others may write to Alice's home directory, to `~/.ssh` or to the file itself (sshd_config(5) and sshd(8), FILES). A permissions problem like this is one way a correct key gets turned down.

The manual gives the reason for the setting: beginners sometimes leave their files open for everyone to write ([sshd_config(5) in Debian 13](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html)). The home directory counts as well as the file, because someone who may write in a directory can rename what is in it and put something else in its place. The refusal is safe but quiet. Alice just sees a password prompt, so look at the permissions before you suspect the key.

**Copying the key.** `ssh-copy-id` does the copy for you (ssh-copy-id(1)). It logs in once with the password, appends the public key to `authorized_keys`, and sets safe permissions.

**Predict.** After the key is installed, which will `ssh alice@srv1` ask for: Alice's password on `srv1`, the key's passphrase, or nothing?

**Task 3.** As Alice on `ws1`, install her public key on `srv1` (give her password one last time), then log in with the key:

```bash on:ws1
ssh-copy-id alice@srv1
ssh alice@srv1 'ls -l ~/.ssh; cat ~/.ssh/authorized_keys'
```

| Command | Meaning |
|---|---|
| `ssh-copy-id alice@srv1` | copy Alice's public key (`~/.ssh/id_ed25519.pub` by default) into her `authorized_keys` on `srv1` |
| `ssh alice@srv1 '…'` | log in and run the quoted commands on `srv1`; the quotes keep `~` and `;` from being read by `ws1`'s shell |
| `ls -l ~/.ssh; cat ~/.ssh/authorized_keys` | on `srv1`: list Alice's `.ssh` folder there, then print the keys it accepts |

### What happened

```text
/usr/bin/ssh-copy-id: INFO: Source of key(s) to be installed: "/home/alice/.ssh/id_ed25519.pub"
/usr/bin/ssh-copy-id: INFO: attempting to log in with the new key(s), to filter out any that are already installed
/usr/bin/ssh-copy-id: INFO: 1 key(s) remain to be installed -- if you are prompted now it is to install the new keys
alice@srv1's password:

Number of key(s) added: 1
…
Enter passphrase for key '/home/alice/.ssh/id_ed25519':
total 4
-rw------- 1 alice alice 91 Dec 16 05:08 authorized_keys
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBtalN4Usarr+B+kPMysao2KnIpLR3QR5TcoDFBiDHaZ alice@ws1
```

**`ssh-copy-id`.** It found Alice's public key file. First it tried logging in with that key, to skip any key already installed. It wasn't, so 1 key remained. It logged in with the password and added the key: `Number of key(s) added: 1`.

**The second command.** This time `ssh` asked for the **passphrase**, the secret that unlocks Alice's own file on `ws1`. It did not ask for anything `srv1` knows. On `srv1`, `authorized_keys` now exists with permission `600` (`-rw-------`), and its one line is exactly the public key you printed in Part 2.

`srv1`'s log shows how she got in. Its lines are written by `sshd-session`, the process OpenSSH 10 starts for each connection:

```bash on:srv1
journalctl -u ssh --no-pager | grep alice | tail -n 3
```

| Part of the command | Meaning |
|---|---|
| `journalctl -u ssh` | show the system log for the `ssh` service, `sshd`'s systemd unit (journalctl(1)) |
| `--no-pager` | print everything at once instead of one screen at a time |
| `grep alice` | keep only lines that mention `alice` |
| `tail -n 3` | keep only the last 3 of those |

```text
Dec 16 05:08:08 srv1 sshd-session[354]: Accepted publickey for alice from 192.168.1.20 port 59610 ssh2: ED25519 SHA256:ICrSFZQ37d++9lmk1/WqhnAPtovuQOjY13v+5i12UFM
Dec 16 05:08:08 srv1 sshd-session[354]: pam_unix(sshd:session): session opened for user alice(uid=1000) by alice(uid=0)
Dec 16 05:08:08 srv1 sshd-session[354]: pam_unix(sshd:session): session closed for user alice
```

| Field of the first line | Meaning |
|---|---|
| `Dec 16 05:08:08 srv1 sshd-session[354]` | when, on which machine, and which process (number 354) wrote it |
| `Accepted publickey for alice` | the method that succeeded, and the account |
| `from 192.168.1.20 port 59610` | `ws1`'s address, and the client's port for this one connection |
| `ssh2` | version 2 of the SSH protocol |
| `ED25519 SHA256:ICrS…` | the type and fingerprint of the key she used: the one `ssh-keygen` printed in Part 2 |

That last field is worth more than it looks. A password login could only tell you which account was used. This line tells you which key opened it. If Alice has one key on her workstation and another on a laptop, and the laptop is stolen, the log can show whether that key was used afterwards, and you can remove that one line without touching the other.

The two `pam_unix` lines come from Pluggable Authentication Modules (PAM), the Linux framework that `sshd` hands each login to. Its session part records her session opening, for the one command, and closing.

```show
title: "Alice logs in with her key"
text: "Step through publickey authentication once her key is in srv1's authorized_keys, as ssh -v on ws1 and srv1's log showed one login."
simplifies: "From a run of this lab after Task 3 (ssh -v -o IdentityAgent=none alice@srv1 true); the key exchange and the key files ssh tried and didn't have are left out. ssh -v doesn't print the signature itself; RFC 4252 §7 says it is sent there."
scene:
  type: ladder
  from: "hardening-ssh-keys after Task 3: ssh -v on ws1, journalctl -u ssh on srv1 (lab run)"
  parties: [{ssh: "ssh on ws1 (alice)"}, {sshd: "sshd on srv1"}]
simulate:
  - caption: "The connection is already encrypted and srv1's host key checked. sshd says which ways in are left: publickey or password. ssh tries publickey first."
    send: [{from: sshd, to: ssh, label: "can continue: publickey,password"}]
  - caption: "ssh offers alice's public key alone, with no signature yet: would srv1 accept this one?"
    send: [{from: ssh, to: sshd, label: "offer ED25519 SHA256:30dA…"}]
  - caption: "sshd finds the same key on line 1 of alice's authorized_keys and answers yes, that one (PK_OK). ssh prints: Server accepts key."
    send: [{from: sshd, to: ssh, label: "accepts key (PK_OK)"}]
    mark: {sshd: {text: "authorized_keys:1", tone: info}}
  - caption: "Only now does ssh unlock the private key: read_passphrase asks for the passphrase on ws1. It signs this session's identifier and sends the signature."
    send: [{from: ssh, to: sshd, label: "signature"}]
    mark: {ssh: {text: "passphrase asked", tone: warn}}
  - caption: "sshd checks the signature with the public key. ssh prints: Authenticated to srv1 using publickey, and srv1 logs Accepted publickey for alice from 192.168.1.20, with the same fingerprint. No password crossed the network."
    send: [{from: sshd, to: ssh, label: "authenticated (publickey)"}]
    mark: {sshd: {text: "Accepted publickey", tone: ok}}
```

```quiz
question: "Alice's key is in authorized_keys, but srv1 still asks for her password. ls -ld ~ on srv1 shows drwxrwxrwx. Why?"
choices:
  - text: "StrictModes: sshd ignores authorized_keys when others may write to her home directory"
    correct: true
    why: "Anyone who can write there could replace the file and add their own key, so sshd doesn't trust it."
  - text: "The key needs to be in known_hosts too"
    why: "known_hosts holds server keys on the client; it plays no part in accepting a user's key."
  - text: "srv1 needs her private key as well"
    why: "The server only ever needs the public key."
```

## Part 4 — Let the agent hold the key

### The idea

Typing a passphrase on every connection is safe but tiring, and people who tire of it remove the passphrase. **ssh-agent** is the compromise (ssh-agent(1)):

1. You unlock the key once.
2. The agent keeps the unlocked key in memory.
3. Each time `ssh` needs a signature, it asks the agent to make one.

The private key never goes to `ssh` or to the server. The agent hands back only signatures.

The idea is nearly as old as SSH. The 1996 paper already describes an agent that never gives out the private keys, only answers to login requests, and it looks ahead to running it on a smart card ([Ylönen, 1996, §3.2](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/index.html)).

Keeping the agent separate has a second benefit. OpenSSH's Damien Miller calls it a deliberately simple program: because it holds private keys, they want as little in it as possible that could be attacked ([SSH agent restriction, 2022](https://www.openssh.com/agent-restrict.html)). The client has to deal with whatever a remote server sends it. The agent only answers a handful of requests, such as add a key, list the public halves, or sign.

### How ssh finds the agent

`ssh-agent` listens on a **Unix socket**: a special file that programs on the same machine use to talk to each other. When it starts, it prints two shell commands. They set `SSH_AUTH_SOCK`, where the socket is, and `SSH_AGENT_PID`, the agent's process identifier (PID). Wrapping the start in `eval` runs those commands in your shell, so every `ssh` you start from it can find the agent.

Printing commands looks odd until you know the restriction behind it. A program can't change the environment of the shell that started it; it can only pass its own on to programs it starts. So the agent prints what should be set, and your shell does the setting. It also explains a common surprise: open a second terminal, and an agent started this way seems to be gone. It is still running, but the new shell was never told where.

The tools around it:

| Command or setting | What it does |
|---|---|
| `ssh-add` | unlocks a key (asking for its passphrase) and gives it to the agent (ssh-add(1)) |
| `ssh-add -l` | lists the keys the agent holds, by fingerprint |
| `AddKeysToAgent yes` in `~/.ssh/config` | makes `ssh` itself hand a key to the agent the first time you unlock it (ssh_config(5)) |

**Predict.** After `ssh-add`, how many times will two `ssh` commands in a row ask for the passphrase?

**Task 4.** As Alice on `ws1`, start an agent, unlock the key, and log in twice. Then set `AddKeysToAgent yes` for every host in `~/.ssh/config`, so `ssh` adds keys to an agent itself. (`-n` stops `ssh` reading the rest of the block.)

```bash on:ws1
eval "$(ssh-agent)"
ssh-add
ssh-add -l
ssh -n alice@srv1 hostname
ssh -n alice@srv1 whoami
printf 'Host *\n    AddKeysToAgent yes\n' >> ~/.ssh/config
ssh -G srv1 | grep -i addkeystoagent
```

| Command | Meaning |
|---|---|
| `eval "$(ssh-agent)"` | start an agent and run the commands it prints, so this shell knows where it is |
| `ssh-add` | unlock Alice's default key and hand it to the agent |
| `ssh-add -l` | list the keys the agent now holds |
| `ssh alice@srv1 hostname`, `… whoami` | two logins in a row, each running one command |
| `printf '…' >> ~/.ssh/config` | append two lines to Alice's client config: `Host *` (the settings below apply to every host) and `AddKeysToAgent yes` |
| `ssh -G srv1` | print every setting `ssh` would use for `srv1`, without connecting (ssh(1)) |
| `grep -i addkeystoagent` | keep the line for that setting, ignoring upper and lower case |

### What happened

```text
Agent pid 473
Enter passphrase for /home/alice/.ssh/id_ed25519:
Identity added: /home/alice/.ssh/id_ed25519 (alice@ws1)
256 SHA256:ICrSFZQ37d++9lmk1/WqhnAPtovuQOjY13v+5i12UFM alice@ws1 (ED25519)
srv1
alice
addkeystoagent true
```

| Line | From | What it tells you |
|---|---|---|
| `Agent pid 473` | `eval "$(ssh-agent)"` | the agent started, as process 473 |
| `Enter passphrase…`, `Identity added…` | `ssh-add` | it unlocked the key and gave it to the agent |
| `256 SHA256:ICrS… (ED25519)` | `ssh-add -l` | the agent holds one key: Alice's, same fingerprint as in Parts 2 and 3 |
| `srv1`, `alice` | the two logins | neither asked for anything |
| `addkeystoagent true` | `ssh -G` | the setting `ssh` would use, after reading every config file (`yes` is printed as `true`) |

Over the whole task, the passphrase was asked once. `ssh -G` is the way to check a config without connecting.

The agent lives as long as its process. `ssh-agent -k` stops it, and `ssh-add -D` empties it.

By default, a key stays loaded for as long as the agent runs. You can ask for less: both the agent and the command that adds keys can set a lifetime, after which the key is dropped ([ssh-agent(1) in Debian 13](https://manpages.debian.org/trixie/openssh-client/ssh-agent.1.en.html)). It is the same trade again. A shorter life means more typing, and less time in which an unlocked key is waiting on an unattended machine.

An agent is only for your own session. While it runs, anyone who is root on `ws1`, or anyone who can reach its socket, can ask it to sign. The agent is designed so that an ordinary user with access can't walk away with a copy of the key, but that goal doesn't cover root (see the fold below).

<details class="deeper"><summary>Going deeper: what an agent protects, and what it doesn't</summary>

The agent doesn't ask who is calling. The draft that describes its protocol says so: it has no authentication of its own, and being able to reach the agent is usually enough to use it. The design goal is narrower, that an attacker with unprivileged access can use the keys but can't walk away with a copy ([SSH Agent Protocol draft, §8](https://www.ietf.org/archive/id/draft-miller-ssh-agent-04.txt)). That still matters. Borrowed access ends when the agent does, while a copied key works until somebody removes it from every server.

Notice the word unprivileged. The unlocked key has to be in the computer's memory for the agent to use it, and an administrator of that computer has powers an ordinary user doesn't. The protocol offers no request that returns a private key, but don't read that as protection from root on the same machine.

OpenSSH has made reading the memory harder. Since version 8.1, keys that aren't being used are kept encrypted there, against attacks that leak small pieces of memory through the hardware ([OpenSSH 8.1 release notes](https://www.openssh.com/txt/release-8.1)).

</details>

```show
title: "ssh asks the agent to sign"
text: "Step through a login once the agent holds alice's key, as ssh -v showed it after Task 4's ssh-add."
simplifies: "From a run of this lab after Task 4 (ssh -v alice@srv1 hostname); the key exchange and the key files ssh tried and didn't have are left out. ssh -v doesn't print the agent's sign request or the signature; ssh-agent(1) and RFC 4252 §7 describe them."
scene:
  type: ladder
  from: "hardening-ssh-keys after Task 4: ssh-add -l, ssh -v alice@srv1 hostname on ws1 (lab run)"
  parties: [{agent: "ssh-agent (ws1)"}, {ssh: "ssh on ws1 (alice)"}, {sshd: "sshd on srv1"}]
simulate:
  - caption: "ssh-add unlocked the key once and gave it to the agent; ssh-add -l lists it: 256 SHA256:30dA… alice@ws1 (ED25519). ssh finds the agent through SSH_AUTH_SOCK and asks which keys it holds."
    send: [{from: ssh, to: agent, label: "which keys?"}, {from: agent, to: ssh, label: "1 key: ED25519 SHA256:30dA…"}]
  - caption: "ssh offers that key to srv1, marked agent in its debug line, and sshd accepts it as before."
    send: [{from: ssh, to: sshd, label: "offer ED25519 (from agent)"}, {from: sshd, to: ssh, label: "accepts key (PK_OK)"}]
  - caption: "ssh hands the data to sign to the agent, which signs with the unlocked key in its memory. No passphrase prompt: the private key never leaves the agent."
    send: [{from: ssh, to: agent, label: "sign this"}, {from: agent, to: ssh, label: "signature"}]
    mark: {agent: {text: "key stays here", tone: ok}}
  - caption: "ssh sends the signature, and srv1 lets alice in: Authenticated to srv1 using publickey. The command's answer comes back: srv1."
    send: [{from: ssh, to: sshd, label: "signature"}, {from: sshd, to: ssh, label: "authenticated, prints srv1"}]
    mark: {sshd: {text: "accepted", tone: ok}}
```

```quiz
question: "Alice's agent holds her unlocked key. What does srv1 receive from it during a login?"
choices:
  - text: "A signature made by the agent"
    correct: true
    why: "The agent signs on ssh's behalf and returns only the signature; the key stays in its memory."
  - text: "The unlocked private key, passed on by ssh"
    why: "Neither ssh nor the server ever gets the private key; that is the point of the agent."
  - text: "The passphrase, so srv1 can unlock the key"
    why: "The passphrase only decrypts the file on ws1 and is never sent anywhere."
```

## Summary

- SSH proves two identities: the server's, with its host key, and the user's, here with a key pair.
- The server signs a value unique to the connection, so an impostor that only knows the public key can't pass.
- On the first connection nobody has vouched for the server. You compared its fingerprint with one read on its own terminal, and the client checked it from then on.
- A changed host key may be a rebuilt server or an impostor, so ask before you remove the old entry.
- A password is shown to every server you log in to. A private key never leaves its owner; only signatures do.
- You protected the private key file with a passphrase, and an empty passphrase failed to open it.
- The server accepts a key listed in the account's authorized_keys file, but ignores that file when others could change it.
- You unlocked the key once into an agent, which signed two logins without asking again. Whoever can reach the agent can use the key.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Host key | The key pair that proves the server is who it claims | Two kinds of key |
| User key | The key pair that proves you are who you claim | Two kinds of key |
| Signature | Proof made with a private key that anyone with the public key can check | Key pairs and signatures |
| Fingerprint | A short summary of a public key that a person can compare | Fingerprints |
| Key exchange | The start of a connection, where both sides agree on fresh encryption keys | Part 1 |
| Trust on first use | Accept a host key once, after checking it another way, and compare it from then on | How the client decides |
| known_hosts | The client's list of host keys it trusts | Two kinds of key |
| authorized_keys | An account's list of public keys that may log in to it | Part 3 |
| Session identifier | A value from the key exchange, different for every connection, that the client signs | Part 3 |
| Passphrase | The secret that encrypts the private key file; it is never sent to the server | Part 2 |
| ssh-agent | A program that keeps unlocked keys in memory and signs with them | Part 4 |

## Verify

```console
labctl check hardening-ssh-keys
```

The **Checks** panel runs the same checks.

## Security lens

- A private key without a passphrase is a password written in a file. A backup, a stolen laptop or a shared home directory gives it away. `ssh-keygen -y -P '' -f KEY` failing tells you a key has one.
- The host-key prompt is the only moment an impostor can slip in. Check the fingerprint out of band. `StrictHostKeyChecking yes` with a managed `/etc/ssh/ssh_known_hosts` removes the prompt altogether.
- An attacker who gets into an account adds a line to `authorized_keys` to come back later.
  - Notice it: `find /home /root -name authorized_keys -newer /etc/hostname` lists `authorized_keys` files changed more recently than `/etc/hostname`, and the `Accepted publickey … SHA256:…` lines in `journalctl -u ssh` show which key was used.
  - Stop it: one key per person, removed when they leave; `authorized_keys` writable by its owner only (`StrictModes`).

## Further consideration

1. Fifty servers each need Alice's new key after she changes laptops. What would you want instead of running `ssh-copy-id` fifty times?
2. Trust on first use asks a person to compare fingerprints. How could an office give its laptops the right host keys before anyone connects?

## Reference

- [OpenSSH users](https://www.openssh.com/users.html): the systems that ship OpenSSH in their base system (Introduction)
- [About SSH](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/about-ssh), GitHub Docs: SSH keys for connecting to GitHub and signing commits (Introduction)
- [RFC 4251 §1–§4](https://www.rfc-editor.org/rfc/rfc4251.html): the three layers of SSH and host keys (Concepts)
- [RFC 4253 §8](https://www.rfc-editor.org/rfc/rfc4253.html#section-8): the server's host key and signature in the key exchange (Part 1)
- [RFC 4252 §7](https://www.rfc-editor.org/rfc/rfc4252.html#section-7): publickey authentication, the query and `SSH_MSG_USERAUTH_PK_OK` (Part 3)
- [RFC 8709](https://www.rfc-editor.org/rfc/rfc8709.html): Ed25519 keys in SSH (Part 2)
- [ssh(1)](https://man.openbsd.org/ssh.1): `user@host`, `known_hosts`, the changed-key warning and `-G` (Parts 1, 4)
- [ssh_config(5)](https://man.openbsd.org/ssh_config.5): `StrictHostKeyChecking`, `HashKnownHosts`, `UpdateHostKeys`, `Host`, `AddKeysToAgent` (Parts 1, 4)
- [ssh-keygen(1)](https://man.openbsd.org/ssh-keygen.1): `-t`, `-l`, `-f`, `-F`, `-R`, `-y`, `-P`, the key files and the passphrase (Parts 1, 2)
- [sshd(8)](https://man.openbsd.org/sshd.8): the `authorized_keys` file format (Part 3)
- [sshd_config(5)](https://man.openbsd.org/sshd_config.5): `StrictModes` (Part 3)
- [ssh-copy-id(1)](https://manpages.debian.org/trixie/openssh-client/ssh-copy-id.1.en.html): what it copies and the permissions it sets (Part 3)
- [journalctl(1)](https://man7.org/linux/man-pages/man1/journalctl.1.html): `-u` and `--no-pager` (Part 3)
- [ssh-agent(1)](https://man.openbsd.org/ssh-agent.1) and [ssh-add(1)](https://man.openbsd.org/ssh-add.1): the agent, `SSH_AUTH_SOCK`, `-l`, `-D`, `-k` (Part 4)
- [SSH: Secure Login Connections over the Internet](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/index.html), Tatu Ylönen, 6th USENIX Security Symposium, 1996: the threats, trust on first use and the first agent (Introduction, Parts 1, 4)
- [The story of the SSH port is 22](https://www.ssh.com/academy/ssh/port), Tatu Ylönen, SSH Academy: the first version in 1995 and the port number (Introduction)
- [The new skeleton key: changing the locks in your network environment](https://web.archive.org/web/20170820162632/https://www.scmagazineuk.com/the-new-skeleton-key-changing-the-locks-in-your-network-environment/article/545848/), Tatu Ylönen, trade magazine article (archived copy): the password sniffer that prompted the first version (Introduction)
- [OpenSSH project history](https://www.openssh.com/history.html): why OpenSSH was started, and Björn Grönvall's repairs (Introduction)
- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html): §4.1 host key trust and ease of use, §4.4 negotiated algorithms, §9.3.7 forward secrecy, §9.4 what each login method assumes (Concepts, Parts 1, 2)
- [RFC 4253 §7.2 and §8](https://www.rfc-editor.org/rfc/rfc4253.html#section-8): the exchange hash and the session identifier (Part 1)
- [RFC 4252 §7](https://www.rfc-editor.org/rfc/rfc4252.html#section-7): why the client may ask first, and what the signature covers (Part 3)
- [RFC 8709 §1](https://www.rfc-editor.org/rfc/rfc8709.html#section-1): the standard describing what OpenSSH already did (Part 2)
- [Ed25519: high-speed high-security signatures](https://ed25519.cr.yp.to/), Bernstein, Duif, Lange, Schwabe and Yang: the design choices and key size (Part 2)
- OpenSSH release notes: [6.5](https://www.openssh.com/txt/release-6.5) Ed25519 and the new key file format, [6.8](https://www.openssh.com/txt/release-6.8) SHA-256 fingerprints and host key updates, [7.8](https://www.openssh.com/txt/release-7.8) the file format as default, [8.0](https://www.openssh.com/txt/release-8.0) pasting a fingerprint, [8.1](https://www.openssh.com/txt/release-8.1) keys in memory, [8.5](https://www.openssh.com/txt/release-8.5) host key updates by default, [8.8](https://www.openssh.com/txt/release-8.8) SHA-1 signatures off, [9.5](https://www.openssh.com/txt/release-9.5) Ed25519 as the default type, [10.0](https://www.openssh.com/txt/release-10.0) the default key exchange (Concepts, Parts 1, 2, 4)
- [OpenSSH private key format](https://raw.githubusercontent.com/openssh/openssh-portable/V_10_0_P1/PROTOCOL.key), OpenSSH 10.0 source: what the file keeps readable, and the wrong-passphrase check (Part 2)
- [SSH agent restriction](https://www.openssh.com/agent-restrict.html), Damien Miller, 2022: why the agent is kept simple (Part 4)
- [SSH Agent Protocol](https://www.ietf.org/archive/id/draft-miller-ssh-agent-04.txt), Damien Miller, Internet-Draft, 2019, §8: what an agent is meant to prevent (Part 4)
- Debian 13 manual pages for the lab's OpenSSH 10.0: [ssh(1)](https://manpages.debian.org/trixie/openssh-client/ssh.1.en.html) randomart, [ssh_config(5)](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html) hashed host names, [ssh-keygen(1)](https://manpages.debian.org/trixie/openssh-client/ssh-keygen.1.en.html) passphrase rounds, [ssh-agent(1)](https://manpages.debian.org/trixie/openssh-client/ssh-agent.1.en.html) key lifetimes, [sshd_config(5)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html) why file modes are checked, [sshd(8)](https://manpages.debian.org/trixie/openssh-server/sshd.8.en.html) which files must not be writable by others (Parts 1–4)
