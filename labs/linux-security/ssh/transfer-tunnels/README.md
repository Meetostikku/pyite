# Copying files, jump hosts and tunnels

## Before you start

- `hardening-ssh-keys`: Alice's key, the agent and `known_hosts`.
- `hardening-ssh-server`: `srv1` takes keys only.
- `basics-linux-network-commands`: `ip route` and `ss`.

## Scenario

`srv1` now takes only keys, and Alice has one. Today she has four jobs, one for each Part of this lab:

1. Put a report on `srv1` (Part 1, with `scp` and `sftp`).
2. Put a small web site on `srv1`, and keep it up to date (Part 2, with `rsync`).
3. Log in to `db1`, a database server on a back network that her workstation has no route to (Part 3, through the jump host `bast1`).
4. Read a status page that only `db1` itself can reach, and show a colleague on `srv1` a draft page that only her own workstation can reach (Part 4, with Secure Shell (SSH) tunnels).

fail2ban from `hardening-ssh-fail2ban` still guards `srv1`: three failed logins from `ws1` within 10 minutes, such as a mistyped user name, ban it for 30 minutes. If `ssh` from `ws1` says `Connection refused`, lift the ban on `srv1` with `fail2ban-client set sshd unbanip 192.168.1.20`.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `ws1` | Linux (Debian 13, systemd) | Alice's workstation; her draft page on `127.0.0.1:8000` | `eth1` `192.168.1.20/24` |
| `sw1` | Linux bridge | the office switch | — |
| `srv1` | Linux (Debian 13, systemd) | the office server (keys only, from lab 2) | `eth1` `192.168.1.10/24` |
| `bast1` | Linux (Debian 13, systemd) | the jump host: on both local area networks (LANs), routes between neither | `eth1` `192.168.1.30/24`, `eth2` `10.0.2.1/24` |
| `db1` | Linux (Debian 13, systemd) | the database server; its status page on `127.0.0.1:8080` | `eth1` `10.0.2.10/24` |

Work on `ws1` as Alice. Her key's passphrase is `blue-kettle-lab`. On `bast1` and `db1` she still has the password `tulip-meadow-42`, because nobody has installed her key there yet. Start an agent first, so you type the passphrase only once:

```bash on:ws1
su - alice
eval "$(ssh-agent)"
ssh-add
```

| Command | What it does |
|---|---|
| `su - alice` | becomes Alice, with her home directory and settings (`-`); every key and file you make from here on is hers |
| `ssh-agent` | starts the agent, a small program that holds unlocked keys in memory and signs logins with them |
| `eval "$(…)"` | runs the two lines `ssh-agent` prints, which tell this shell where to find the agent |
| `ssh-add` | loads Alice's key into the agent; it asks for the passphrase once |

From now on, every `ssh`, `scp`, `sftp` and `rsync` in this shell asks the agent to sign, so none of them asks for the passphrase.

**What's real here.** The SSH software is the real thing: OpenSSH's `ssh` and `sshd`, `scp`, `sftp` and `rsync`, as Debian 13 ships them. Every command, prompt and log line is what you'd see on a real server. Three things are stand-ins:

- Each machine is a container: a Debian 13 system that shares the kernel of PYITE's virtual machine instead of booting its own.
- `sw1` is a Linux bridge playing the office switch.
- `db1` holds no database. Its status page, and Alice's draft page on `ws1`, are a few lines of shell that systemd starts for each connection. Each sends back one fixed line of text, which is enough for `curl` and for the tunnels in Part 4.

None of these changes how SSH behaves.

## Concepts for this lab

### One connection, many channels

Think of an SSH connection as one locked pipe between two machines. Inside it, SSH can carry several separate conversations at once. Each conversation is a **channel**.

A shell is one channel. So is a file copy, and so is each connection that travels through a tunnel. The channels belong to SSH's connection layer, defined in Request for Comments (RFC) 4254. This lab uses four kinds:

| Channel or request | Opened by | What it carries | RFC 4254 |
|---|---|---|---|
| `session` with `subsystem sftp` | the client | the SSH File Transfer Protocol (SFTP), spoken with `sftp-server` on the server | §6.5 |
| `session` with `exec` | the client | one command and its input and output, such as `rsync --server` | §6.5 |
| `direct-tcpip` | the client | a Transmission Control Protocol (TCP) connection the *server* opens onward, to a host and port the client names | §7.2 |
| `tcpip-forward`, then `forwarded-tcpip` | the client asks; the server opens | the server listens on a port, and hands each connection on it back to the client | §7.1, §7.2 |

One detail of `direct-tcpip` matters in Parts 3 and 4. The client names a host and port, but the *server* makes the onward connection. So the name means what it means *on the server*. If Alice's channel to `db1` asks for `127.0.0.1`, she gets `db1` itself, not her own workstation.

### Who checks what

Every new SSH connection does the two checks of lab 1, even when it runs inside another one:

- the client checks the server's host key against `known_hosts`;
- the server checks who the user is, here with Alice's key.

Alice's agent and her `~/.ssh/config` file make both checks automatic, which is why she set them up first.

## Part 1 — Copying files: scp and sftp

### The idea

`scp` copies a file the way `cp` does. The only difference is `host:` in front of a path on the other machine. `sftp` opens a session you can look around in, like a file manager on the command line.

Both log in over SSH first. So Alice's key, the host key check and `srv1`'s rules all apply, just as for `ssh`.

### How they work now

Both tools speak SFTP to the server. On the server, `sshd` runs the SFTP side as a separate program, `/usr/lib/openssh/sftp-server`. Debian's `sshd_config` names it on its `Subsystem sftp` line.

Older `scp` worked differently. It used the Secure Copy Protocol (SCP), which ran a second `scp` on the server through the shell. That was hard to make safe with odd file names, so since OpenSSH 9.0 `scp` uses SFTP instead. `scp -O` still uses the old protocol (scp(1)).

A remote path after `host:` that doesn't start with `/` starts in your home directory on that server.

**Predict.** `scp ~/reports/visitors.csv srv1:` names no folder on `srv1`. Where will the file land?

**Task 1.** As Alice on `ws1`, copy her report to `srv1` with `scp`, then look at it with `sftp`:

```bash on:ws1
scp ~/reports/visitors.csv srv1:
sftp srv1
```

| Part | Meaning |
|---|---|
| `~/reports/visitors.csv` | the source, a file on `ws1` |
| `srv1:` | the destination: host `srv1`, and an empty path after the colon |
| `sftp srv1` | logs in to `srv1` and gives you an `sftp>` prompt |

At the `sftp>` prompt, list the remote and local folders, fetch the file back under another name, and quit:

```bash on:ws1
pwd
ls -l
lls ~/reports
get visitors.csv /tmp/check.csv
bye
```

| `sftp` command | Acts on | What it does |
|---|---|---|
| `pwd` | `srv1` | prints the folder you're in on the server |
| `ls -l` | `srv1` | lists that folder, in long form |
| `lls ~/reports` | `ws1` | lists a local folder (the `l` means local) |
| `get visitors.csv /tmp/check.csv` | both | copies the server's file to `ws1`, under a new name |
| `bye` | | ends the session |

### What happened

```text
Connected to srv1.
sftp> pwd
Remote working directory: /home/alice
sftp> ls -l
-rw-r--r--    ? alice    alice          40 Dec 16 05:10 visitors.csv
sftp> lls ~/reports
visitors.csv
sftp> get visitors.csv /tmp/check.csv
Fetching /home/alice/visitors.csv to /tmp/check.csv
sftp> bye
```

`scp` found nothing after the colon, so it used the starting folder of an SFTP login: Alice's home on `srv1`. `pwd` confirms it: `/home/alice`.

The `ls -l` line reads like a local `ls -l`: the permissions `-rw-r--r--`, a `?` in the column where `ls` shows a link count, the owner and group `alice`, the size of 40 bytes, the time, and the name. The owner is `alice` because `sftp-server` ran as Alice and wrote the file.

In `sftp`, commands without an `l` act on the server, and commands with one (`lls`, `lcd`) act on `ws1`. Neither tool asked for a passphrase, because both went through Alice's agent.

```show
title: "scp opens an SFTP session"
text: "Step through scp copying visitors.csv into alice's home on srv1, as scp -v printed it on ws1."
simplifies: "From a run of this lab after Task 1's setup (scp -v ~/reports/visitors.csv srv1:); the key exchange is left out. -v doesn't print the SFTP requests themselves; sftp-server(8) and the SFTP draft describe them."
scene:
  type: ladder
  from: "hardening-ssh-transfer-tunnels ws1: scp -v ~/reports/visitors.csv srv1: (lab run)"
  parties: [{scp: "scp on ws1"}, {ssh: "ssh on ws1"}, {sshd: "sshd on srv1"}, {sftp: "sftp-server"}]
simulate:
  - caption: "scp doesn't connect by itself: it starts ssh, asking for the command sftp on srv1. scp -v prints: Executing: program /usr/bin/ssh host srv1, command sftp."
    send: [{from: scp, to: ssh, label: "run ssh srv1, command sftp"}]
  - caption: "ssh checks srv1's host key and logs alice in with her key, as any login does: Authenticated to srv1 using publickey."
    send: [{from: ssh, to: sshd, label: "login (publickey)"}, {from: sshd, to: ssh, label: "authenticated"}]
  - caption: "ssh opens a session channel and asks for the sftp subsystem: Sending subsystem: sftp. sshd starts the program its Subsystem line names, /usr/lib/openssh/sftp-server, as alice."
    send: [{from: ssh, to: sshd, label: "session: subsystem sftp"}, {from: sshd, to: sftp, label: "start, as alice"}]
  - caption: "scp sends SFTP requests through the channel: open visitors.csv for writing, write its 40 bytes, close. sftp-server does each with alice's permissions and answers with a status."
    send: [{from: scp, to: sftp, label: "open, write, close"}, {from: sftp, to: scp, label: "status OK"}]
  - caption: "sshd reports the channel's exit-status 0, and ssh prints the totals: sent 3920, received 4624 bytes, for a 40-byte file. On srv1, /home/alice/visitors.csv is 40 bytes, owned by alice."
    send: [{from: sshd, to: ssh, label: "exit-status 0"}]
    mark: {sftp: {text: "40 B", tone: ok}}
```

```quiz
question: "Why does scp ~/f srv1:/etc/f fail for Alice, though she logged in fine?"
choices:
  - text: "sftp-server writes as Alice, and Alice may not write in /etc on srv1"
    correct: true
    why: "The copy runs with the logged-in user's permissions on the server, like any command she runs there."
  - text: "scp can only copy into the home directory"
    why: "Any path works if the user may write there; the home directory is only the default."
  - text: "srv1 allows only key logins, and scp needs a password"
    why: "scp uses the same SSH login as ssh, key included."
```

## Part 2 — Keeping a folder in step: rsync

### The idea

Copying a whole web site every time one page changes wastes time and bandwidth. `rsync` compares both sides and sends only what differs. With `-a` it also keeps each file's times, permissions and links, so the copy really is a copy.

### How rsync works

Over SSH, `rsync` logs in and starts a second copy of itself on the other side, `rsync --server`, in a session `exec` channel. The two then compare notes (rsync(1)):

1. The sender lists every file with its size and modification time.
2. The receiver treats a file as unchanged when both match its own copy, and skips it.
3. For a changed file, the receiver sends checksums of the blocks of its old copy. The sender sends back only the blocks the receiver lacks.

Step 2 is why keeping times matters. Without `-t` (part of `-a`), each copy gets the time it was written, so the times never match and every run sends everything again.

`-a` stands for `-rlptgoD`: recurse into folders, and keep links, permissions, times, group, owner (as root) and devices. The trailing slash on the source matters too: `site/` copies what is *in* `site`, while `site` copies the folder itself into the destination.

**Predict.** You run the same `rsync -a` twice in a row. How many files will the second run send?

**Task 2.** As Alice on `ws1`, put the web site on `srv1` with `rsync`, keeping its times. Run it twice with `-v` and once with `-n` (a dry run) after changing a page:

```bash on:ws1
rsync -av ~/site/ srv1:site/
rsync -av ~/site/ srv1:site/
echo '<p>Opening hours: 8 to 18</p>' >> ~/site/index.html
rsync -avn ~/site/ srv1:site/
rsync -av ~/site/ srv1:site/
ssh srv1 ls -l --time-style=long-iso site
```

| Part | Meaning |
|---|---|
| `-a` | archive: recurse, and keep links, permissions, times, group, owner and devices |
| `-v` | verbose: list each file it sends |
| `-n` | dry run: show what it *would* send, and change nothing |
| `~/site/` | the source; the trailing slash means "what is inside `site`" |
| `srv1:site/` | the destination: `site` in Alice's home on `srv1` |
| `echo '…' >> ~/site/index.html` | adds a line to one page, so it changes size and time |
| `ssh srv1 ls -l --time-style=long-iso site` | lists the copy on `srv1`, with full dates |

### What happened

```text
sending incremental file list
created directory site
./
index.html
style.css
img/
img/logo.txt

sent 368 bytes  received 111 bytes  958.00 bytes/sec
total size is 76  speedup is 0.16
sending incremental file list

sent 153 bytes  received 13 bytes  332.00 bytes/sec
total size is 76  speedup is 0.46
sending incremental file list
index.html

sent 166 bytes  received 20 bytes  372.00 bytes/sec
total size is 106  speedup is 0.57 (DRY RUN)
sending incremental file list
index.html

sent 261 bytes  received 42 bytes  606.00 bytes/sec
total size is 106  speedup is 0.35
total 12
drwxr-xr-x 2 alice alice 4096 2026-12-16 05:07 img
-rw-r--r-- 1 alice alice   55 2026-12-16 05:10 index.html
-rw-r--r-- 1 alice alice   34 2026-11-02 09:00 style.css
```

Each run prints the files it sends, then two summary lines. Read the first run's:

- `sent 368 bytes  received 111 bytes`: everything that crossed the connection, file lists and checksums included.
- `total size is 76`: the size of the files in the site, 25 + 34 + 17 bytes for `index.html`, `style.css` and `logo.txt`.
- `speedup is 0.16`: the total size divided by the bytes sent and received, 76 ÷ (368 + 111). Below 1 means the bookkeeping cost more than the data, which is normal for files this small.

Now the four runs. The first made the folder and sent every file. The second found the same sizes and times on both sides and sent none, only the file list. The new line made `index.html` 30 bytes longer, so the total grew from 76 to 106. The dry run listed only `index.html` and copied nothing, and the real run then sent only that file.

The listing on `srv1` shows `style.css` still at its original time, 2 November, which `-a` kept. `index.html` carries the time you changed it on `ws1`, copied across with the content.

```show
title: "rsync sends only what changed"
text: "Step through Task 2's four rsync runs on ws1: the first sends everything, the second nothing, and after one page changes, only that page."
simplifies: "Output printed in this lab's README; the blank line before each summary is left out."
scene: {type: terminal, host: "alice@ws1: ~", prompt: "$", from: "hardening-ssh-transfer-tunnels Task 2 on ws1 (printed in this README)"}
simulate:
  - caption: "The first run makes the folder on srv1 and lists every file it sends. The site is 76 bytes: 25 + 34 + 17 for index.html, style.css and logo.txt. The file lists cost more than the data, so speedup is below 1."
    run:
      cmd: rsync -av ~/site/ srv1:site/
      out: |
        sending incremental file list
        created directory site
        ./
        index.html
        style.css
        img/
        img/logo.txt
        sent 368 bytes  received 111 bytes  958.00 bytes/sec
        total size is 76  speedup is 0.16
      hl: {"created directory site": info, "total size is 76": info}
  - caption: "The same command again lists no file at all. Every file has the same size and time on both sides, because -a kept the times, so only the file list crossed."
    run:
      cmd: rsync -av ~/site/ srv1:site/
      out: |
        sending incremental file list
        sent 153 bytes  received 13 bytes  332.00 bytes/sec
        total size is 76  speedup is 0.46
      hl: {"sending incremental file list": ok}
  - caption: "One line added to index.html makes it 30 bytes longer: the total is now 106. A dry run (-n) lists only index.html, and changes nothing."
    run:
      cmd: "echo '<p>Opening hours: 8 to 18</p>' >> ~/site/index.html; rsync -avn ~/site/ srv1:site/"
      out: |
        sending incremental file list
        index.html
        sent 166 bytes  received 20 bytes  372.00 bytes/sec
        total size is 106  speedup is 0.57 (DRY RUN)
      hl: {"index.html": warn, "(DRY RUN)": info}
  - caption: "The real run sends only index.html. On srv1, style.css still carries its original time, 2 November, kept by -a; index.html carries the time it changed on ws1."
    run:
      cmd: rsync -av ~/site/ srv1:site/; ssh srv1 ls -l --time-style=long-iso site
      out: |
        sending incremental file list
        index.html
        sent 261 bytes  received 42 bytes  606.00 bytes/sec
        total size is 106  speedup is 0.35
        total 12
        drwxr-xr-x 2 alice alice 4096 2026-12-16 05:07 img
        -rw-r--r-- 1 alice alice   55 2026-12-16 05:10 index.html
        -rw-r--r-- 1 alice alice   34 2026-11-02 09:00 style.css
      hl: {"index.html": ok, "2026-11-02 09:00": info}
```

```quiz
question: "Alice runs rsync -rv (no -t) on the same folder twice. What does the second run do?"
choices:
  - text: "It checks every file again and rewrites them, because the times on srv1 don't match"
    correct: true
    why: "Without -t the copies get the time they were written, so size and time differ and rsync can't skip them."
  - text: "It sends nothing, as rsync always compares checksums"
    why: "rsync compares size and modification time unless you add -c; checksums only decide which blocks to send."
  - text: "It deletes the copies on srv1"
    why: "rsync deletes only with --delete."
```

## Part 3 — Through a jump host

### The idea

`db1` sits on a back network that `ws1` has no route to, on purpose. Only `bast1` is on both networks. A **jump host** (or bastion) is the one door into such a network. One door is easy to watch and to lock down.

Alice could log in to `bast1` and run `ssh` again from there, but she shouldn't. Her key would have to live on `bast1`, or her agent be forwarded to it, and whoever is root on `bast1` could use either.

### How ProxyJump works

`ssh -J bast1 db1`, or `ProxyJump bast1` in `~/.ssh/config`, keeps her key on `ws1` (ssh(1), ssh_config(5)):

1. `ssh` logs in to `bast1` and opens a `direct-tcpip` channel there, to `db1` port 22. `bast1` looks up the name `db1` and makes that TCP connection.
2. A *second* `ssh`, on `ws1`, runs its own SSH connection to `db1` through that channel.

The inner connection is encrypted from `ws1` to `db1`, so `bast1` passes on bytes it can't read. `db1`'s host key is checked against `ws1`'s `known_hosts`, and Alice's agent on `ws1` signs both logins.

```show
title: "ProxyJump: an SSH connection inside an SSH connection"
text: "Step through ssh db1 with ProxyJump bast1, once Alice's key is installed on both."
simplifies: "The office switch is left out, and each login is one step; both are the full host check and publickey authentication of lab 1."
stage:
  nodes:
    ws1: {at: [60, 140], icon: "🧑", label: "alice on ws1"}
    bast1: {at: [300, 140], kind: server, label: "bast1"}
    db1: {at: [540, 140], kind: server, label: "db1"}
  links:
    - ws1-bast1
    - bast1-db1
simulate:
  - caption: "ssh connects to bast1, checks bast1's host key and logs Alice in with her key."
    send: [{from: ws1, to: bast1, label: "SSH login", color: "#1c7ed6"}]
    ports: {bast1:ws1: {text: "alice", tone: ok}}
  - caption: "Instead of a shell, it asks bast1 for a direct-tcpip channel to db1 port 22. bast1 looks up db1 and opens a TCP connection to 10.0.2.10."
    send: [{from: ws1, to: bast1, label: "direct-tcpip db1:22", color: "#1c7ed6"}, {from: bast1, to: db1, label: "TCP SYN :22", color: "#1c7ed6", at: 0.7}]
  - caption: "A second ssh on ws1 now talks to db1 through that channel: db1's host key is checked against ws1's known_hosts, and Alice's key logs her in. bast1 only sees encrypted bytes, and Alice has a shell on db1 without her key ever leaving ws1."
    send: [{path: [ws1, bast1, db1], label: "SSH to db1 (inner)", color: "#e8590c"}]
    ports: {db1:bast1: {text: "alice", tone: ok}}
```

**Predict.** `db1` logs where each login comes from. Which address will it show for Alice's login through `bast1`?

**Task 3.** As Alice on `ws1`, work through these steps:

1. See that `db1` is out of reach.
2. Copy her key to `bast1`.
3. Tell `ssh` to reach `db1` through `bast1`.
4. Copy her key to `db1` the same way, and log in.

Accept each new host key the first time. On the bastion you can compare the fingerprint from its console first, as in lab 1.

(`-n` stops `ssh` from reading the rest of the block as its input.)

```bash on:ws1
ping -c1 -W1 10.0.2.10
ssh -n db1 true
ssh-copy-id bast1
printf '\nHost db1\n    ProxyJump bast1\n' >> ~/.ssh/config
ssh -G db1 | grep -i proxyjump
ssh-copy-id db1
ssh db1 'hostname; echo $SSH_CONNECTION'
```

| Command | What it does |
|---|---|
| `ping -c1 -W1 10.0.2.10` | one ping (`-c1`) to `db1`, waiting at most 1 second (`-W1`) |
| `ssh db1 true` | tries a direct login that runs the do-nothing command `true` |
| `ssh-copy-id bast1` | logs in to `bast1` with her password, once, and adds her public key to `~/.ssh/authorized_keys` there |
| `printf '…' >> ~/.ssh/config` | adds a `Host db1` block with `ProxyJump bast1` to her client settings |
| `ssh -G db1 \| grep -i proxyjump` | `-G` prints the settings `ssh` would use for `db1`, without connecting; `grep` picks the jump line |
| `ssh-copy-id db1` | the same as for `bast1`, but now through `bast1`, because it reads the same `~/.ssh/config` |
| `ssh db1 '…'` | logs in with her key and runs two commands: print `db1`'s name, and the `SSH_CONNECTION` variable |

On `db1`, read how she got in:

```bash on:db1
journalctl -u ssh --no-pager | grep Accepted | tail -n 2
```

This reads the log of the `ssh` service (`-u ssh`) without a pager, keeps the `Accepted` lines, one per successful login, and shows the last two.

### What happened

```text
ping: connect: Network is unreachable
ssh: connect to host db1 port 22: Network is unreachable
/usr/bin/ssh-copy-id: INFO: Source of key(s) to be installed: ssh-add -L
/usr/bin/ssh-copy-id: INFO: attempting to log in with the new key(s), to filter out any that are already installed
/usr/bin/ssh-copy-id: INFO: 1 key(s) remain to be installed -- if you are prompted now it is to install the new keys
…
Number of key(s) added: 1
…
proxyjump bast1
…
Number of key(s) added: 1
…
db1
10.0.2.1 32980 10.0.2.10 22
```

On `db1`:

```text
Dec 16 05:10:15 db1 sshd-session[298]: Accepted password for alice from 10.0.2.1 port 32974 ssh2
Dec 16 05:10:15 db1 sshd-session[333]: Accepted publickey for alice from 10.0.2.1 port 32980 ssh2: ED25519 SHA256:ICrSFZQ37d++9lmk1/WqhnAPtovuQOjY13v+5i12UFM
```

The first two lines are the "before": `ping` found no route to the back network, and a direct `ssh db1` failed too. `ws1` can't reach `db1` on its own.

Each `ssh-copy-id` asked you to accept a new host key, and for Alice's password on that server, once. Its `INFO` lines say it took the key to install from the agent (`ssh-add -L`). `ssh -G` printed `proxyjump bast1`, so the new `Host db1` block is in force.

`SSH_CONNECTION` holds four fields: the client's address and port, then the server's. Here that is `10.0.2.1` port `32980`, talking to `10.0.2.10` port `22`. The client address is `bast1`'s back address, because `bast1` made the TCP connection. That answers the prediction.

`db1`'s log tells the same story. Read each line as: time, host, process, then `Accepted <method> for <user> from <address> port <port>`. The first login, from `ssh-copy-id`, used the password. The second used the key, and the log names its type and fingerprint. Both came from `10.0.2.1`, and the second has the same client port, `32980`, as `SSH_CONNECTION`.

```quiz
question: "Alice uses ProxyJump bast1 to reach db1. Someone is root on bast1. What can they see of her db1 session?"
choices:
  - text: "That ws1 is connected to db1 port 22, and how many bytes flow, but not what she types"
    correct: true
    why: "The inner SSH connection is encrypted end to end between ws1 and db1; bast1 only relays it."
  - text: "Everything, because bast1 decrypts and re-encrypts the traffic"
    why: "That is what logging in to bast1 and running ssh from there would do; ProxyJump doesn't."
  - text: "Nothing at all, not even that a connection exists"
    why: "bast1 opened the TCP connection to db1 itself, so it knows about it."
```

## Part 4 — Tunnels: local and remote forwarding

### The idea

`db1`'s status page listens on `127.0.0.1:8080`. That is `db1`'s own loopback address, which only programs on `db1` can reach, so nothing on the network can open the page.

SSH can carry a connection to it anyway, through a **tunnel**:

- A **local forward** (`-L`) makes a port on `ws1` lead, through SSH, to a host and port the server can reach. Alice uses one to read `db1`'s page.
- A **remote forward** (`-R`) is the reverse: a port on the *server* leads back, through SSH, to something `ws1` can reach. Alice uses one so a colleague on `srv1` can see her draft page.

### How forwarding works

| | `ssh -L 8080:127.0.0.1:8080 db1` | `ssh -R 9000:127.0.0.1:8000 srv1` |
|---|---|---|
| the spec reads | listen on local port 8080; send each connection to `127.0.0.1:8080` as the server sees it | listen on the server's port 9000; send each connection to `127.0.0.1:8000` as `ws1` sees it |
| who listens | `ssh` on `ws1`, on `127.0.0.1:8080` | `sshd` (Alice's session) on `srv1`, on `127.0.0.1:9000` |
| each connection becomes | a `direct-tcpip` channel | a `forwarded-tcpip` channel |
| who makes the onward connection | `db1`, to *its* `127.0.0.1:8080` | `ssh` on `ws1`, to *its* `127.0.0.1:8000` |

Two more options keep a tunnel running without a shell: `-N` runs no command, and `-f` puts `ssh` in the background once it has logged in (ssh(1)).

```show
title: "A local forward to db1's loopback page"
text: "Step through curl on ws1 reaching db1's 127.0.0.1:8080 through ssh -L."
simplifies: "The jump through bast1 is drawn as one hop; it is the ProxyJump channel of Part 3."
stage:
  nodes:
    curl: {at: [60, 60], icon: "⌨", label: "curl on ws1"}
    ssh: {at: [60, 220], icon: "🔑", label: "ssh -L (ws1)"}
    sshd: {at: [380, 220], kind: server, label: "db1 · sshd"}
    web: {at: [380, 60], icon: "📄", label: "db1 127.0.0.1:8080"}
  links:
    - curl-ssh
    - ssh-sshd
    - sshd-web
simulate:
  - caption: "curl connects to 127.0.0.1:8080 on ws1. ssh is the one listening there."
    send: [{from: curl, to: ssh, label: "GET /", color: "#e8590c"}]
  - caption: "ssh opens a direct-tcpip channel and asks db1 to connect to 127.0.0.1 port 8080, which, on db1, is db1 itself."
    send: [{from: ssh, to: sshd, label: "direct-tcpip 127.0.0.1:8080", color: "#1c7ed6"}]
  - caption: "db1's sshd connects to its own loopback page and passes the request on. The page only ever sees a local connection."
    send: [{from: sshd, to: web, label: "GET /", color: "#e8590c"}]
  - caption: "The reply comes back the same way, encrypted between db1 and ws1, and curl prints db1's status page: a page no other machine could reach is now one command away on ws1."
    send: [{from: web, to: sshd, label: "200 OK", color: "#c2255c"}, {from: sshd, to: ssh, label: "200 OK", color: "#c2255c", at: 0.6}, {from: ssh, to: curl, label: "200 OK", color: "#c2255c", at: 1.2}]
```

**Predict.** With the `-L` tunnel up, could `srv1` use `http://192.168.1.20:8080/` to reach `db1`'s page?

**Task 4.** As Alice on `ws1`, try the page through the jump host, then open a local forward in the background and fetch it:

```bash on:ws1
ssh -n db1 curl -s http://127.0.0.1:8080/
ssh -f -N -L 8080:127.0.0.1:8080 db1
ss -ltnp | grep 8080
curl -s http://127.0.0.1:8080/
```

| Command | What it does |
|---|---|
| `ssh db1 curl -s http://127.0.0.1:8080/` | runs `curl` *on `db1`* and shows its output; `-s` hides the progress bar |
| `ssh -f -N -L 8080:127.0.0.1:8080 db1` | opens the local forward and goes to the background |
| `ss -ltnp \| grep 8080` | lists listening (`-l`) TCP (`-t`) sockets with numeric ports (`-n`) and the process that owns each (`-p`), and keeps the 8080 lines |
| `curl -s http://127.0.0.1:8080/` | fetches the page from `ws1`'s own port 8080, which is the tunnel |

**Task 5.** Still on `ws1`, look at the draft page locally, then publish it on `srv1`'s port 9000 with a remote forward. On `srv1`, fetch it:

```bash on:ws1
curl -s http://127.0.0.1:8000/
ssh -f -N -R 9000:127.0.0.1:8000 srv1
```

```bash on:srv1
ss -ltnp | grep 9000
curl -s http://127.0.0.1:9000/
```

The `-R` spec reads: on `srv1`, listen on port 9000, and send each connection back to `127.0.0.1:8000` as `ws1` sees it.

### What happened

```text
db1 status: inventory database up, 3 tables, last backup 02:00
LISTEN 0      128        127.0.0.1:8080       0.0.0.0:*    users:(("ssh",pid=998,fd=6))
LISTEN 0      128            [::1]:8080          [::]:*    users:(("ssh",pid=998,fd=3))
db1 status: inventory database up, 3 tables, last backup 02:00
ws1 draft: new holiday rota, not published yet
```

On `srv1`:

```text
LISTEN 0      128        127.0.0.1:9000       0.0.0.0:*    users:(("sshd-session",pid=1082,fd=11))
LISTEN 0      128            [::1]:9000          [::]:*    users:(("sshd-session",pid=1082,fd=10))
ws1 draft: new holiday rota, not published yet
```

Read an `ss` line from left to right:

| Field | Example | Meaning |
|---|---|---|
| State | `LISTEN` | waiting for connections |
| two numbers | `0` `128` | queue sizes; not needed here |
| local address and port | `127.0.0.1:8080` | where it listens |
| peer address and port | `0.0.0.0:*` | wildcards: a listening socket has no peer yet |
| process | `("ssh",pid=998,fd=6)` | the program that owns the socket, its process identifier (PID) and file descriptor |

On `ws1` the listener is `ssh`, the local forward. On `srv1` it is the `sshd-session` process of Alice's connection, the remote forward. Each listens twice, on `127.0.0.1` and on `::1`, the IPv4 and IPv6 loopback addresses.

That answers the prediction: no. The listening side binds to the loopback addresses unless told otherwise, so only programs on that machine can use the tunnel. A server setting (`GatewayPorts`) or a bind address on the client changes that (ssh(1), sshd_config(5)).

Each `curl` became a channel in an SSH connection Alice already had: the first line came from `db1` by a plain `ssh` command, the second through the tunnel, the same text both times. To close a tunnel, end its `ssh`: `pkill -u alice -f 'ssh -f -N'` on `ws1` stops every one of Alice's background `ssh` commands started with `-f -N`.

```quiz
question: "Alice runs ssh -L 5432:127.0.0.1:5432 db1. Which machine's 127.0.0.1:5432 does a program on ws1 reach through localhost:5432?"
choices:
  - text: "db1's, because db1 makes the onward connection"
    correct: true
    why: "In a direct-tcpip channel the server connects to the host and port named, so 127.0.0.1 is db1 itself."
  - text: "ws1's own, because 127.0.0.1 is always the local machine"
    why: "It is, but the target address is used on db1, where the connection is made."
  - text: "bast1's, because the connection goes through it"
    why: "bast1 only relays the inner SSH connection; the forward is set up with db1."
```

## Verify

```console
labctl check hardening-ssh-transfer-tunnels
```

The **Checks** panel runs the same checks.

## Security lens

- A tunnel goes round a firewall. Anyone who may log in can use `-L` to reach what only the server reaches, and `-R` to expose their own machine. `AllowTcpForwarding no` (or `local`/`remote`) in `sshd_config` takes that away from accounts that only need a shell or file copy.
- On a jump host, forwarding is the job; a shell is not. A `Match Group` block with `PermitTTY no` and `ForceCommand /usr/sbin/nologin` lets users jump through it without working on it.
- Notice tunnels: `ss -ltnp` shows `sshd` listening on odd ports (remote forwards). With `LogLevel VERBOSE`, `sshd` logs each forwarding request.
- Never forward your agent (`ssh -A`) to a host you don't fully trust: root there can make your agent sign. ProxyJump needs no agent forwarding.
- `scp` and `sftp` give full SSH access too. For accounts that should only copy files, `ForceCommand internal-sftp` with `ChrootDirectory` limits them to SFTP in one folder.

## Further consideration

1. The office wants `db1` reachable only through `bast1`, and `bast1` reachable only from the office LAN. Which settings on `db1`'s `sshd` and on `bast1` would enforce each half?
2. A remote forward opened from a home laptop can bring a service on the home network onto an office server. Should the office allow `-R` at all, and how would it find one in use?

## Reference

- [RFC 4254 §6.5, §7.1, §7.2](https://www.rfc-editor.org/rfc/rfc4254#section-7): `session`, `subsystem` and `exec`; `tcpip-forward`, `forwarded-tcpip` and `direct-tcpip` channels (Concepts, Parts 1, 3, 4)
- [scp(1)](https://man.openbsd.org/scp.1): `host:path`, the SFTP protocol by default and `-O` (Part 1)
- [sftp(1)](https://man.openbsd.org/sftp.1): `ls`, `lls`, `get`, `put`, `bye` (Part 1)
- [OpenSSH 9.0 release notes](https://www.openssh.com/txt/release-9.0): scp switching to the SFTP protocol, and why (Part 1)
- [rsync(1)](https://download.samba.org/pub/rsync/rsync.1): `-a` and what it stands for, the trailing slash, `-n`, the size-and-time check and remote shell transport (Part 2)
- [ssh(1)](https://man.openbsd.org/ssh.1): `-J`, `-L`, `-R`, `-N`, `-f`, `-G`, `SSH_CONNECTION`, and the warning about `-A` (Parts 3, 4, Security lens)
- [ssh_config(5)](https://man.openbsd.org/ssh_config.5): `ProxyJump`, `Host` blocks (Part 3)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-l`, `-t`, `-n`, `-p` (Part 4)
- [curl(1)](https://curl.se/docs/manpage.html): `-s` (Part 4)
- [sshd_config(5)](https://man.openbsd.org/sshd_config.5): `Subsystem`, `GatewayPorts`, `AllowTcpForwarding`, `PermitTTY`, `ForceCommand`, `ChrootDirectory`, `LogLevel` (Parts 1, 4, Security lens)
