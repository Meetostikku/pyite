# Keys, known_hosts and the agent

## Before you start

- `hardening-primer`: attack surface and least privilege.
- `basics-linux-network-commands`: `ip`, `ping` and `ss`.
- `users-accounts-sudo`: `su -` and why root's power should be handed out carefully.

## Scenario

Alice works at `ws1` and logs in to `srv1`, the office server, over Secure Shell (SSH). Today she types a password every time. The office wants two changes. First, she should use a key instead of a password. Second, each time she connects, she should know that the machine answering really is `srv1`.

In this lab you make Alice's first connection and check the server's identity. Then you give her a key pair, install the public half on `srv1`, and let an agent type her passphrase for her.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `ws1` | Linux (Debian 13, systemd) | Alice's workstation, the SSH client | `eth1` `192.168.1.20/24` |
| `sw1` | Linux bridge | the office switch | — |
| `srv1` | Linux (Debian 13, systemd) | the office server | `eth1` `192.168.1.10/24` |
| `bast1` | Linux (Debian 13, systemd) | a jump host between the office and the back local area network (LAN) (lab 3) | `eth1` `192.168.1.30/24`, `eth2` `10.0.2.1/24` |
| `db1` | Linux (Debian 13, systemd) | the database server on the back LAN (lab 3) | `eth1` `10.0.2.10/24` |

Every terminal you open from the topology starts as `root`. On `ws1`, become Alice with `su - alice` before each Part, so that the keys and settings you make are hers. Alice's password on the servers is `tulip-meadow-42`.

**What's real here.** The machines are containers: small Linux systems that share one virtual machine. The SSH parts are not simulated. `ssh` and `sshd` are the OpenSSH that Debian 13 ships, and every prompt, file and log line you meet is what a real server shows. Three things stand in for real life:

- **The out-of-band check.** In an office you'd get `srv1`'s fingerprint from its administrator. Here you read it on `srv1`'s own terminal, which the lab network can't tamper with.
- **Shared secrets.** Alice's password and her key's passphrase are printed in this workbook so that the checks and **Start solved** can use them. Real ones are known to their owner alone.
- **The cards.** The animated cards are drawings, not captures. They slow down steps that take a few milliseconds on the real connection.

## Concepts for this lab

### What SSH is

SSH gives you a command line on another computer across a network that anyone might be listening to. Everything you type and everything the other computer prints travels encrypted. It replaced `telnet` and `rlogin`, which sent every keystroke, passwords included, as plain text.

You run a program called `ssh`, the **client**. On the server, a program called `sshd` (the SSH daemon, a program that runs in the background) listens for connections. It starts a session for each user who proves who they are. This lab uses OpenSSH, the version every Linux distribution ships. The primer (`hardening-primer`) explains why remote access is the one door every server keeps open.

The protocol is defined in a family of Request for Comments (RFC) documents. RFC 4251 splits it into three layers, one on top of the other. All three run inside one Transmission Control Protocol (TCP) connection to port 22:

| Layer | Question it answers | RFC | Part of this lab |
|---|---|---|---|
| transport | Is this the right server, and can nobody read or change what we send? | 4253 | Part 1 |
| user authentication | Who is the user, and may they log in? | 4252 | Parts 2–4 |
| connection | What runs inside: a shell, a file copy, a forwarded port? | 4254 | lab 3 |

### Key pairs and signatures

SSH proves identities with **public-key cryptography**. A **key pair** is two linked numbers: a **private key** and a **public key**.

The owner uses the private key to **sign** a piece of data. Anyone with the public key can check that signature. Nobody can make a valid signature without the private key.

Think of a wax seal. Everyone in town knows what your seal looks like (the public key), but only you own the ring that makes it (the private key). Where the picture stops: a real seal can be copied, but a signature can't be forged without the private key, and each signature fits only the data it was made over.

So the public half can be copied anywhere, and the private half never leaves its owner.

### Two kinds of key

SSH uses key pairs twice, for two different questions:

- **The host key** proves the *server* is who it claims. Every server has its own key pair in `/etc/ssh/ssh_host_*_key`, made once when it is set up. The client keeps the public halves of servers it trusts in `~/.ssh/known_hosts`.
- **The user key** proves *you* are who you claim. You make a key pair on your own computer. The public half goes into `~/.ssh/authorized_keys` on every server you may log in to.

Part 1 is about the host key. Parts 2 to 4 are about Alice's user key.

### Fingerprints

A public key is hundreds of characters long, too long for a person to compare. A **fingerprint** is a short summary of it. The same key always gives the same fingerprint, and a different key gives a different one.

OpenSSH writes it as `SHA256:` followed by the key's Secure Hash Algorithm 256 (SHA-256) hash, in base64 (letters, digits, `+` and `/`). Comparing two fingerprints is how a person compares two keys.

## Part 1 — Is this really srv1?

### The idea

Your password is only as safe as the machine you type it into. Suppose someone on the network answers in `srv1`'s place. Your connection is still encrypted, but it is encrypted to *them*, and you hand them your password.

The transport layer stops this with the host key. At the start of every connection, the two sides agree on fresh keys to encrypt it: the **key exchange**. During it, the server signs a value unique to this connection with its private host key. The client checks the signature against the public key it expects for that server's name (RFC 4253 §8). An impostor doesn't have `srv1`'s private key, so it can't make that signature.

### How the client decides

The first time, the client has no key to compare with. So OpenSSH shows you the server's fingerprint and asks. This is called **trust on first use**. You must check the fingerprint some other way the first time, and after that the client checks it for you.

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
text: "Step through Alice's first ssh to srv1: the host key arrives, known_hosts has nothing, and Alice decides. Lines show what ssh talks to: srv1 over the network, and its known_hosts file on ws1."
simplifies: "The key exchange, which agrees on the session keys, is folded into one step; only the ed25519 host key is shown."
stage:
  nodes:
    alice: {at: [60, 120], icon: "🧑", label: "alice on ws1"}
    kh: {at: [60, 260], icon: "📄", label: "~/.ssh/known_hosts"}
    srv1: {at: [400, 120], kind: server, label: "srv1 · sshd"}
  links:
    - alice-srv1
    - alice-kh
tables:
  "what ssh knows":
    columns: [item, value]
    rows: []
simulate:
  - caption: "ssh opens a TCP connection to srv1 port 22. Both sides send a version line, then agree on keys that will encrypt everything after this."
    send: [{from: alice, to: srv1, label: "SSH-2.0-OpenSSH…", color: "#1c7ed6"}]
  - caption: "srv1 sends its public host key and a signature over this session, made with its private host key. The signature proves srv1 holds that private key."
    send: [{from: srv1, to: alice, label: "host key + signature", color: "#1c7ed6"}]
    tables: {"what ssh knows": {set: [["host key", "ssh-ed25519, checked signature"]]}}
  - caption: "ssh looks srv1 up in known_hosts and finds nothing. It can't tell a real srv1 from an impostor, so it shows the fingerprint and asks Alice."
    send: [{from: alice, to: kh, label: "srv1?", color: "#1c7ed6"}]
    tables: {"what ssh knows": {set: [["known_hosts", "no entry for srv1"]]}}
    ports: {alice:srv1: {text: "unknown host", tone: warn}}
  - caption: "Alice compares the fingerprint with the one from srv1's console. They match, so she types yes, and ssh writes the key into known_hosts."
    send: [{from: alice, to: kh, label: "add srv1's key", color: "#2b8a3e"}]
    tables: {"what ssh knows": {set: [["known_hosts", "srv1 → ssh-ed25519 …"]]}}
    ports: {alice:srv1: {text: "trusted", tone: ok}}
  - caption: "Only now does user authentication start: srv1 asks who Alice is, and she gives her password, safely, to the right server."
    send: [{from: srv1, to: alice, label: "password?", color: "#1c7ed6"}, {from: alice, to: srv1, label: "password", color: "#e8590c", at: 0.6}]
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

**There are three lines, not one.** `srv1` has two more host keys besides the Ed25519 one: an `ssh-rsa` and an `ecdsa-sha2-nistp256` key. Once Alice was logged in, `srv1` sent them too, and `ssh` added them. It trusted them because they arrived over a connection it had already checked with the Ed25519 key.

<details class="deeper"><summary>Going deeper: UpdateHostKeys, known_hosts.old and removing an entry</summary>

Adding the extra host keys is the `UpdateHostKeys` setting, on by default (ssh_config(5)). `known_hosts.old`, which you'll see in Part 2, is the copy `ssh` kept before that change.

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

A key pair works differently. She proves she has the private key by signing something, and the private key itself never crosses the network.

### How ssh-keygen makes one

`ssh-keygen -t ed25519` makes an **Ed25519** key pair. Ed25519 is a modern type of signature key: the keys are short and signing is fast (RFC 8709 defines its use in SSH). It is already the default type in this OpenSSH, so `-t` only makes the choice plain.

It writes two files (ssh-keygen(1)):

| File | Holds | Permissions |
|---|---|---|
| `~/.ssh/id_ed25519` | the private key, encrypted with the passphrase | `600`, only Alice |
| `~/.ssh/id_ed25519.pub` | the public key, one line of text | `644`, anyone may read |

The **passphrase** encrypts the private key file. Without one, anyone who copies the file (from a backup, or a stolen laptop) can log in as Alice. With one, the file is useless until someone types the passphrase.

<details class="deeper"><summary>Going deeper: what kind of key Ed25519 is</summary>

Ed25519 is an elliptic-curve signature scheme. RFC 8709 defines how SSH carries its keys and signatures. Its public key is 256 bits, which is the `256` you saw in front of `srv1`'s fingerprint in Part 1.

</details>

```show
title: "What ssh-keygen writes"
text: "Step through ssh-keygen making Alice's key pair."
simplifies: "The key derivation that turns the passphrase into an encryption key (bcrypt_pbkdf, 16 rounds by default) is shown as one step."
stage:
  nodes:
    kg: {at: [60, 140], icon: "⌨", label: "ssh-keygen"}
    priv: {at: [380, 50], icon: "🔒", label: "id_ed25519 (600)"}
    pub: {at: [380, 230], icon: "📄", label: "id_ed25519.pub (644)"}
  links:
    - kg-priv
    - kg-pub
tables:
  "alice's key pair":
    columns: [file, contains, who may read]
    rows: []
simulate:
  - caption: "ssh-keygen picks a random private key and computes the public key from it. The public key can't be turned back into the private one."
  - caption: "Alice types a passphrase twice. ssh-keygen turns it into an encryption key and encrypts the private key with it."
    send: [{from: kg, to: priv, label: "encrypted private key", color: "#2b8a3e"}]
    tables: {"alice's key pair": {set: [["id_ed25519", "private key, encrypted", "alice only"]]}}
  - caption: "The public key goes into a one-line text file ending in a comment, alice@ws1. This is the half she will hand out."
    send: [{from: kg, to: pub, label: "ssh-ed25519 AAAA… alice@ws1", color: "#1c7ed6"}]
    tables: {"alice's key pair": {set: [["id_ed25519.pub", "public key", "anyone"]]}}
  - caption: "The result: two files in ~/.ssh. The private one stays on ws1, readable by Alice alone and locked by the passphrase. The public one is the half that goes into srv1's authorized_keys in Part 3."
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

To prove she holds the matching private key, her client signs the **session identifier**. That is a value both sides worked out during this connection's key exchange, and it is different every connection. So a signature someone recorded yesterday is useless today.

### How publickey authentication runs

RFC 4252 §7 has the client ask first, then sign:

1. The client sends the public key alone: "would you accept this one?"
2. `sshd` looks for it in `authorized_keys`. If it's there, it answers "yes, that one" (`SSH_MSG_USERAUTH_PK_OK`).
3. The client unlocks the private key (this is when the passphrase is asked) and sends a signature.
4. `sshd` checks the signature with the public key and lets Alice in.

**Why a correct key sometimes "doesn't work".** `sshd` refuses key files that others could tamper with. With its default `StrictModes yes`, it ignores `authorized_keys` if others may write to Alice's home directory, to `~/.ssh` or to the file itself (sshd_config(5)). That is the most common reason a correct key is turned down.

**Copying the key.** `ssh-copy-id` does the copy for you (ssh-copy-id(1)). It logs in once with the password, appends the public key to `authorized_keys`, and sets safe permissions.

```show
title: "Alice logs in with her key"
text: "Step through publickey authentication once her key is in srv1's authorized_keys."
simplifies: "The encrypted transport and the session identifier being signed are not drawn; only the authentication messages are."
stage:
  nodes:
    alice: {at: [60, 120], icon: "🧑", label: "alice on ws1"}
    srv1: {at: [380, 120], kind: server, label: "srv1 · sshd"}
    ak: {at: [380, 260], icon: "📄", label: "alice's authorized_keys"}
  links:
    - alice-srv1
    - srv1-ak
simulate:
  - caption: "ssh offers Alice's public key, without any signature yet: would srv1 accept this key for alice?"
    send: [{from: alice, to: srv1, label: "publickey? ssh-ed25519 …", color: "#1c7ed6"}]
  - caption: "sshd reads authorized_keys in Alice's home and finds the same key on one of its lines."
    send: [{from: srv1, to: ak, label: "look up key", color: "#1c7ed6"}]
  - caption: "sshd answers PK_OK. Now ssh unlocks the private key, asking for the passphrase, and signs this session's identifier."
    send: [{from: srv1, to: alice, label: "PK_OK", color: "#2b8a3e"}]
  - caption: "The signature goes to srv1. sshd checks it with the public key; it matches, so Alice is in without sending a password."
    send: [{from: alice, to: srv1, label: "signature", color: "#e8590c"}]
    ports: {srv1:alice: {text: "accepted", tone: ok}}
```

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

The two `pam_unix` lines come from Pluggable Authentication Modules (PAM), the Linux framework that `sshd` hands each login to. Its session part records her session opening, for the one command, and closing.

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

### How ssh finds the agent

`ssh-agent` listens on a **Unix socket**: a special file that programs on the same machine use to talk to each other. When it starts, it prints two shell commands. They set `SSH_AUTH_SOCK`, where the socket is, and `SSH_AGENT_PID`, the agent's process identifier (PID). Wrapping the start in `eval` runs those commands in your shell, so every `ssh` you start from it can find the agent.

The tools around it:

| Command or setting | What it does |
|---|---|
| `ssh-add` | unlocks a key (asking for its passphrase) and gives it to the agent (ssh-add(1)) |
| `ssh-add -l` | lists the keys the agent holds, by fingerprint |
| `AddKeysToAgent yes` in `~/.ssh/config` | makes `ssh` itself hand a key to the agent the first time you unlock it (ssh_config(5)) |

```show
title: "ssh asks the agent to sign"
text: "Step through a login once the agent holds Alice's key."
simplifies: "The agent protocol's own messages are named loosely; publickey authentication is the same as in Part 3."
stage:
  nodes:
    ssh: {at: [60, 120], icon: "⌨", label: "ssh"}
    agent: {at: [60, 270], icon: "🔑", label: "ssh-agent"}
    srv1: {at: [400, 120], kind: server, label: "srv1 · sshd"}
  links:
    - ssh-srv1
    - ssh-agent
simulate:
  - caption: "ssh finds the agent through SSH_AUTH_SOCK and asks which keys it holds."
    send: [{from: ssh, to: agent, label: "list keys", color: "#1c7ed6"}]
  - caption: "It offers that public key to srv1, which answers PK_OK as before."
    send: [{from: ssh, to: srv1, label: "publickey?", color: "#1c7ed6"}, {from: srv1, to: ssh, label: "PK_OK", color: "#2b8a3e", at: 0.6}]
  - caption: "ssh hands the data to sign to the agent. The agent signs with the unlocked key it keeps in memory: no passphrase prompt."
    send: [{from: ssh, to: agent, label: "sign this", color: "#1c7ed6"}, {from: agent, to: ssh, label: "signature", color: "#2b8a3e", at: 0.6}]
  - caption: "ssh sends the signature, and srv1 lets Alice in. The private key stayed inside the agent the whole time."
    send: [{from: ssh, to: srv1, label: "signature", color: "#e8590c"}]
    ports: {srv1:ssh: {text: "accepted", tone: ok}}
```

**Predict.** After `ssh-add`, how many times will two `ssh` commands in a row ask for the passphrase?

**Task 4.** As Alice on `ws1`, start an agent, unlock the key into it, and log in twice. Then make `ssh` add the key to an agent by itself from now on, with `AddKeysToAgent yes` for every host in `~/.ssh/config`:

```bash on:ws1
eval "$(ssh-agent)"
ssh-add
ssh-add -l
ssh alice@srv1 hostname
ssh alice@srv1 whoami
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

An agent is only for your own session. While it runs, anyone who is root on `ws1`, or anyone who can reach its socket, can ask it to sign. They still can't copy the key out.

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

## Verify

```console
labctl check hardening-ssh-keys
```

The **Checks** panel runs the same checks.

## Security lens

- A private key without a passphrase is a password written in a file. A backup, a stolen laptop or a shared home directory gives it away. `ssh-keygen -y -P '' -f KEY` failing tells you a key has one.
- The host-key prompt is the only moment an impostor can slip in. Check the fingerprint out of band. `StrictHostKeyChecking yes` with a managed `/etc/ssh/ssh_known_hosts` removes the prompt altogether.
- An attacker who gets into an account adds a line to `authorized_keys` to come back later. Notice it: `find /home /root -name authorized_keys -newer /etc/hostname` lists `authorized_keys` files changed more recently than `/etc/hostname`, and the `Accepted publickey … SHA256:…` lines in `journalctl -u ssh` show which key was used.
- Stop it: one key per person, removed when they leave; `authorized_keys` writable by its owner only (`StrictModes`).

## Further consideration

1. Fifty servers each need Alice's new key after she changes laptops. What would you want instead of running `ssh-copy-id` fifty times?
2. Trust on first use asks a person to compare fingerprints. How could an office give its laptops the right host keys before anyone connects?

## Reference

- [RFC 4251 §1–§4](https://www.rfc-editor.org/rfc/rfc4251): the three layers of SSH and host keys (Concepts)
- [RFC 4253 §8](https://www.rfc-editor.org/rfc/rfc4253#section-8): the server's host key and signature in the key exchange (Part 1)
- [RFC 4252 §7](https://www.rfc-editor.org/rfc/rfc4252#section-7): publickey authentication, the query and `SSH_MSG_USERAUTH_PK_OK` (Part 3)
- [RFC 8709](https://www.rfc-editor.org/rfc/rfc8709): Ed25519 keys in SSH (Part 2)
- [ssh(1)](https://man.openbsd.org/ssh.1): `user@host`, `known_hosts`, the changed-key warning and `-G` (Parts 1, 4)
- [ssh_config(5)](https://man.openbsd.org/ssh_config.5): `StrictHostKeyChecking`, `HashKnownHosts`, `UpdateHostKeys`, `Host`, `AddKeysToAgent` (Parts 1, 4)
- [ssh-keygen(1)](https://man.openbsd.org/ssh-keygen.1): `-t`, `-l`, `-f`, `-F`, `-R`, `-y`, `-P`, the key files and the passphrase (Parts 1, 2)
- [sshd(8)](https://man.openbsd.org/sshd.8): the `authorized_keys` file format (Part 3)
- [sshd_config(5)](https://man.openbsd.org/sshd_config.5): `StrictModes` (Part 3)
- [ssh-copy-id(1)](https://manpages.debian.org/trixie/openssh-client/ssh-copy-id.1.en.html): what it copies and the permissions it sets (Part 3)
- [journalctl(1)](https://man7.org/linux/man-pages/man1/journalctl.1.html): `-u` and `--no-pager` (Part 3)
- [ssh-agent(1)](https://man.openbsd.org/ssh-agent.1) and [ssh-add(1)](https://man.openbsd.org/ssh-add.1): the agent, `SSH_AUTH_SOCK`, `-l`, `-D`, `-k` (Part 4)
