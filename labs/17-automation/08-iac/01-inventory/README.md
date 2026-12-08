# Inventory, ad-hoc commands and facts

## Before you start

- `auto-reading-config-as-code`: why configuration belongs in files under version control, and what drift is.
- `auto-config-as-code-frr`: a hand-made pipeline (`diff.sh`, `deploy.sh`) that pushes intent to one FRR router over Secure Shell (SSH). This series replaces those home-made scripts with the two tools most teams use.

## Scenario

You have joined the network team as its first automation engineer. The team runs three Free Range Routing (FRR) routers, `r1`, `r2` and `r3`, and a Domain Name System (DNS) server, `ns1`. Today every change is typed by hand into each router. Over this series you will move all of it into code on one machine, `controller`: router configuration with **Ansible**, DNS records with **OpenTofu**, and finally a pipeline that checks every change before and after it lands.

Every node has a port on a separate management network, `192.168.0.0/24`, through switch `sw1`. That network is never routed: it exists so `controller` can log in to the routers even when their routing is broken. The routers start with nothing configured but their hostname. In this lab you teach Ansible which routers exist and how to reach them.

| Node | Role | Management address (`eth1`) | Loopback |
|---|---|---|---|
| `controller` | automation host: Ansible 2.17, OpenTofu 1.7 | `192.168.0.10/24` | — |
| `ns1` | DNS server for `lab.example` (BIND) | `192.168.0.53/24` | — |
| `sw1` | management switch (Linux bridge) | — | — |
| `r1` | FRR router | `192.168.0.1/24` | `10.255.0.1/32` (from lab 2) |
| `r2` | FRR router | `192.168.0.2/24` | `10.255.0.2/32` (from lab 2) |
| `r3` | FRR router | `192.168.0.3/24` | `10.255.0.3/32` (from lab 2) |

The fabric links `r1–r2` (`10.0.1.0/31`), `r2–r3` (`10.0.2.0/31`) and `r1–r3` (`10.0.3.0/31`) are cabled but unaddressed: Ansible configures them in the next lab.

## Concepts for this lab

### Infrastructure as code

**Infrastructure as code** means the state you want your network to be in is written down in text files, and a program makes the network match them. The files go in version control (git), so every change has an author, a reason and a review, and you can always answer "what changed last Tuesday?". Compare that with the 3 a.m. hand edit in `auto-config-as-code-frr`: nobody could say what the router should look like, only what it looked like now.

Two tools dominate, and they split the work the way this series does:

- **Ansible** logs in to machines and makes them match a description: files, packages, services, router configuration. It needs nothing installed on the managed machine except SSH and Python (and for network devices without Python, it has network modules that speak the device's command line instead).
- **Terraform**, and its open-source fork **OpenTofu**, manage objects behind an Application Programming Interface (API): cloud servers, DNS records, load balancers. They keep a record (the *state*) of every object they created, so they can tell you exactly what a change will add, modify or delete before it does. Labs 5 to 7 cover OpenTofu.

### How Ansible reaches a router

Ansible is *agentless*: there is no Ansible daemon on `r1`. For each task it opens an SSH session (as the `netops` account, with `controller`'s key), copies a small Python program called a **module** to a temporary directory, runs it with the router's own Python, reads the JavaScript Object Notation (JSON) result the module prints, and deletes the program. The same SSH session is reused for the next task, which is why a second command to the same host is fast.

```mermaid
sequenceDiagram
  participant C as controller (ansible)
  participant R as r1 (sshd + python3)
  C->>R: SSH login as netops (key)
  C->>R: copy module (Python) to a temp dir
  R->>R: python3 module, prints JSON
  R-->>C: {"changed": false, "ping": "pong"}
  C->>R: delete the temp dir
```

<details class="deeper"><summary>Going deeper: what one Ansible task really does over SSH</summary>

The diagram above is the outline. With default settings, one task on `r1` goes like this:

1. **Connect once, reuse.** Ansible runs the system `ssh` with `ControlMaster=auto` and
   `ControlPersist=60s`. The first task opens a master connection (key exchange and login); every
   later task to `r1` within 60 seconds opens a new channel inside it, with no new handshake.
2. **Build a payload.** The module and the small library code it imports are zipped into one
   self-contained Python file, called **AnsiballZ**, with the task's arguments inside.
3. **Copy and run.** Ansible creates a temporary directory under `~/.ansible/tmp` on `r1`, copies
   the file there over the SSH File Transfer Protocol (SFTP) or `scp`, runs it with the discovered Python, then removes the
   directory. With `pipelining = True` in `ansible.cfg`, it skips the copy and feeds the payload to
   Python's standard input instead, saving round trips per task.
4. **Read one JSON object.** The module prints a single JSON object to standard output and exits.
   Ansible reads the reserved keys: `changed`, `failed`, `msg`, `rc`, `stdout`, `stderr`,
   `ansible_facts` (merged into the host's variables) and `unreachable` (set by Ansible itself
   when steps 1–3 fail).

**Parallelism.** `forks` (default 5, `-f` on the command line) is how many hosts Ansible works on
at once. Each task runs on every targeted host before the next task starts, unless a play says
otherwise (`strategy: free`, or `serial` for rolling batches).

**Where a variable comes from.** A host's variables are merged from many places: the inventory,
`group_vars/` and `host_vars/` folders, facts, the play, the command line (`-e`, which always
wins). Ansible's documentation lists over twenty levels of precedence. `ansible-inventory --host r2`
shows the result of the inventory part of that merge.

</details>

Each FRR router here is an Alpine Linux container with OpenSSH and Python 3, so Ansible manages it exactly as it would a Linux server. A router without Python (most commercial ones) uses Ansible's `network_cli` connection instead, which types command-line interface (CLI) commands over SSH and reads the text back; see Implementation notes.

### The inventory

The **inventory** is Ansible's list of machines, sorted into **groups**. It answers two questions: which hosts does a command run on, and how do I connect to each one? It is usually a YAML Ain't Markup Language (YAML) file:

```yaml
all:
  children:
    routers:            # a group
      hosts:
        r1:             # the name Ansible uses for the host
          ansible_host: 192.168.0.1   # the address it connects to
```

`all` contains every host. `routers` is a group you define; a host can be in many groups (`routers`, `site_a`, `frr`), and a command can target a host, a group, or a pattern such as `routers:!r3`. Variables that start with `ansible_` are **connection variables**: `ansible_host` (where to connect), `ansible_user` (as whom), `ansible_port`. Settings that apply to every host live in `ansible.cfg`, which Ansible reads from the directory you run it in.

### Ad-hoc commands, modules and facts

An **ad-hoc command** runs one module on a set of hosts, without writing a playbook: `ansible <pattern> -m <module> -a '<arguments>'`. It is the automation equivalent of logging in to every router and typing one line. Three modules cover most ad-hoc use:

| Module | What it does | When to use it |
|---|---|---|
| `ping` | logs in and runs Python; answers `pong` | "can Ansible manage this host at all?" |
| `command` (the default) | runs a program directly, no shell | one command, no pipes or `*` |
| `shell` | runs a line through `/bin/sh` | you need `|`, `>`, `&&` |

**Facts** are what the `setup` module learns about a host: its operating system, interfaces and addresses, memory, Python version, about 700 lines of JSON for one router here. Playbooks gather facts at the start of a play by default, so templates and conditions can use them (`{{ ansible_eth1.ipv4.address }}`). A **fact cache** keeps them on disk between runs, so the next play doesn't have to log in to learn them again, and so you have a snapshot of every router you can search with `jq`.

## Part 1 — An inventory of the routers

### Telling Ansible what exists

Ansible can only manage hosts it knows about. Before you add anything, see what the starting project on `controller` already says:

```bash on:controller
cd /root/iac/ansible
cat ansible.cfg inventory.yml
ansible-inventory --graph
```

```text
[defaults]
inventory = inventory.yml
remote_user = netops
interpreter_python = auto_silent
all:
  children:
    routers:
      hosts:
        r1:
          ansible_host: 192.168.0.1
@all:
  |--@ungrouped:
  |--@routers:
  |  |--r1
```

`ansible.cfg` points at the inventory, logs in as `netops` everywhere, and finds Python on each host by itself (`interpreter_python = auto_silent`). The SSH key and "accept a new host key once" come from `/root/.ssh/config`, which Ansible's SSH uses like any other SSH client. The inventory knows only `r1`.

```show
title: Ansible's SSH sessions on the management network
text: "Live: SSH (TCP 22) on controller's management port. Every ansible command opens one session per router, in parallel."
live:
  link: controller:eth1
  filter: tcp port 22
  label: "SSH (Ansible)"
  color: "#1c7ed6"
simulate:
  - caption: "ansible routers -m ping: one SSH session to every host in the group, at the same time (5 at a time by default)."
    send:
      - {path: [controller, sw1, r1], label: "SSH: run ping module", color: "#1c7ed6"}
      - {path: [controller, sw1, r2], label: "SSH: run ping module", color: "#1c7ed6"}
      - {path: [controller, sw1, r3], label: "SSH: run ping module", color: "#1c7ed6"}
  - caption: "Each router runs the module with its own Python and prints JSON back over the same session."
    send:
      - {path: [r1, sw1, controller], label: "pong", color: "#2b8a3e"}
      - {path: [r2, sw1, controller], label: "pong", color: "#2b8a3e"}
      - {path: [r3, sw1, controller], label: "pong", color: "#2b8a3e"}
```

Try the group and a host that is not listed yet:

```bash on:controller
ansible routers -m ping
ansible r2 -m ping
```

```text
r1 | SUCCESS => {
    "ansible_facts": {
        "discovered_interpreter_python": "/usr/bin/python3.12"
    },
    "changed": false,
    "ping": "pong"
}
[WARNING]: Could not match supplied host pattern, ignoring: r2
[WARNING]: No hosts matched, nothing to do
```

Read the `r1` result field by field. `SUCCESS` means the module ran and did not fail. `changed: false` means it changed nothing on the host: every module reports this, and later labs depend on it. `discovered_interpreter_python` is the Python that Ansible found and will use on `r1` from now on. `r2` is not an error: Ansible simply has no such host, so it does nothing, which is exactly the danger of an out-of-date inventory.

**Predict.** If you list a host whose address nothing answers on, will Ansible report it as `FAILED`, or as something else? Why might the difference matter to a script that runs Ansible?

**Task 1.** Add `r2` (`192.168.0.2`) and `r3` (`192.168.0.3`) to the `routers` group in `/root/iac/ansible/inventory.yml`, then ping the whole group, one line per host:

```yaml
all:
  children:
    routers:
      hosts:
        r1:
          ansible_host: 192.168.0.1
        r2:
          ansible_host: 192.168.0.2
        r3:
          ansible_host: 192.168.0.3
```

```bash on:controller
ansible-inventory --graph
ansible-inventory --host r2
ansible routers -m ping -o
```

```text
@all:
  |--@ungrouped:
  |--@routers:
  |  |--r1
  |  |--r2
  |  |--r3
{
    "ansible_host": "192.168.0.2"
}
r1 | SUCCESS => {"ansible_facts": {"discovered_interpreter_python": "/usr/bin/python3.12"},"changed": false,"ping": "pong"}
r2 | SUCCESS => {"ansible_facts": {"discovered_interpreter_python": "/usr/bin/python3.12"},"changed": false,"ping": "pong"}
r3 | SUCCESS => {"ansible_facts": {"discovered_interpreter_python": "/usr/bin/python3.12"},"changed": false,"ping": "pong"}
```

### What if a host is down?

Point Ansible at an address nothing answers on. The `,` after the address makes `-i` take a list of hosts instead of a file:

```bash on:controller
ansible all -i 192.168.0.9, -m ping
```

```text
192.168.0.9 | UNREACHABLE! => {
    "changed": false,
    "msg": "Failed to connect to the host via ssh: ssh: connect to host 192.168.0.9 port 22: Host is unreachable",
    "unreachable": true
}
```

### What happened

`ping` is not an Internet Control Message Protocol (ICMP) ping: it proves the whole management path works, from SSH login with the key, through the `netops` account, to running Python. Ansible keeps two kinds of failure apart. `UNREACHABLE` means it never got to run the module (network, SSH or login), and `FAILED` means the module ran and reported an error. A wrapper script, like the pipeline in lab 7, should treat both as a stop, but the fix is different: one is your management network, the other is your change.

Step through the two kinds of failure, one run each:

```show
title: UNREACHABLE and FAILED are different failures
text: Simulated. Two runs that both go wrong, at different stages.
simulate:
  - caption: "ansible all -i 192.168.0.9, -m ping. SSH's connection attempt never gets an answer, so the module never runs: UNREACHABLE. The fault is in the management network or the login."
    send: [{path: [controller, sw1], label: "SSH SYN · dst 192.168.0.9", color: "#1c7ed6", drop: "no host at 192.168.0.9"}]
  - caption: "A module that reaches r2 and runs but reports an error, say a command that exits non-zero, comes back FAILED. The fault is in your change, not the path."
    send:
      - {path: [controller, sw1, r2], label: "SSH: run module", color: "#1c7ed6"}
      - {path: [r2, sw1, controller], label: "failed: true", color: "#c92a2a", at: 0.5}
    ports: {r2:eth1: {text: module ran · error, tone: bad}}
```

The inventory is also documentation: `ansible-inventory --host r2` shows every variable Ansible will use for `r2`, merged from every source. When a playbook does something surprising to one router, that is the first place to look.

> **Think about it:** a real network has hundreds of devices, and they come and go. Ansible can read a *dynamic* inventory from a source of truth such as NetBox instead of a file. What would you gain, and what new way could things fail?

```quiz
question: "Ansible reports a host as UNREACHABLE. What does that tell you?"
choices:
  - text: "It never got to run the module: the network, SSH or the login failed"
    correct: true
    why: "UNREACHABLE is about the management path; FAILED means the module ran and reported an error."
  - text: "The module ran and returned an error"
    why: "That's FAILED; the fix for it is in your change, not your management network."
  - text: "The host answered an ICMP ping but not SSH"
    why: "Ansible's ping module doesn't use ICMP at all; it logs in with SSH and runs Python."
```

```quiz
question: "What does a successful ansible -m ping prove about r2?"
choices:
  - text: "SSH login with the key works, the netops account works, and Python runs on r2"
    correct: true
    why: "The ping module exercises the whole path Ansible needs to manage the router."
  - text: "r2 answers ICMP echo requests"
    why: "The ping module is not an ICMP ping; r2 could block ICMP and still pass."
  - text: "r2's FRR configuration is correct"
    why: "It says nothing about FRR; it only proves Ansible can run modules there."
```

## Part 2 — Ad-hoc commands and facts

### One command, every router

An ad-hoc command is for questions and one-off fixes: "which FRR version is everywhere?", "is `eth1` up on all routers?". Run the default `command` module (no `-m` needed), then `shell` when you need a pipe:

```bash on:controller
ansible routers -m command -a "vtysh -c 'show version'" -o
ansible r1 -a "ip -br addr show eth1"
ansible r1 -m shell -a "ip -br addr | grep eth"
```

```text
r2 | CHANGED | rc=0 | (stdout) FRRouting 10.4.1_git (r2) on Linux(6.8.0-151-generic).\nCopyright 1996-2005 Kunihiro Ishi
r1 | CHANGED | rc=0 | (stdout) FRRouting 10.4.1_git (r1) on Linux(6.8.0-151-generic).\nCopyright 1996-2005 Kunihiro Ishi
r3 | CHANGED | rc=0 | (stdout) FRRouting 10.4.1_git (r3) on Linux(6.8.0-151-generic).\nCopyright 1996-2005 Kunihiro Ishi
r1 | CHANGED | rc=0 >>
eth1@if7416      UP             192.168.0.1/24 fe80::a8c1:abff:fe40:49c4/64
r1 | CHANGED | rc=0 >>
eth0@if7399      UP             172.20.20.22/24 3fff:172:20:20::16/64 fe80::42:acff:fe14:1416/64
eth2@if7411      UP             fe80::a8c1:abff:fe2c:aa1f/64
eth3@if7415      UP             fe80::a8c1:abff:fe15:3c00/64
eth1@if7416      UP             192.168.0.1/24 fe80::a8c1:abff:fe40:49c4/64
```

Three things to notice. The hosts answer in a different order each time, because Ansible works on up to five hosts at once (`-f` changes that number). `rc=0` is the program's exit code. And every `command` result says `CHANGED`: Ansible can't know whether an arbitrary program changed anything, so it assumes it did. That one word is the seed of lab 3.

`eth2` and `eth3`, the fabric links, have only link-local IPv6 addresses: nothing configures them yet.

### Facts

Now ask the `setup` module what it knows about `r1`, filtered to two topics:

```bash on:controller
ansible r1 -m setup -a "filter=ansible_distribution*"
ansible r1 -m setup -a filter=ansible_eth1
```

```text
r1 | SUCCESS => {
    "ansible_facts": {
        "ansible_distribution": "Alpine",
        "ansible_distribution_file_parsed": true,
        "ansible_distribution_file_path": "/etc/alpine-release",
        "ansible_distribution_file_variety": "Alpine",
        "ansible_distribution_major_version": "3",
        "ansible_distribution_release": "NA",
        "ansible_distribution_version": "3.20.7",
        "discovered_interpreter_python": "/usr/bin/python3.12"
    },
    "changed": false
}
r1 | SUCCESS => {
    "ansible_facts": {
        "ansible_eth1": {
            "active": true,
            "device": "eth1",
            "ipv4": {
                "address": "192.168.0.1",
                "broadcast": "",
                "netmask": "255.255.255.0",
                "network": "192.168.0.0",
                "prefix": "24"
            },
            "ipv6": [
                {
                    "address": "fe80::a8c1:abff:fe40:49c4",
                    "prefix": "64",
                    "scope": "link"
                }
            ],
            "macaddress": "aa:c1:ab:40:49:c4",
            "mtu": 1500,
            "promisc": false,
            "speed": 10000,
            "type": "ether"
        },
        "discovered_interpreter_python": "/usr/bin/python3.12"
    },
    "changed": false
}
```

`setup` reports `changed: false`, because it only reads. Every key under `ansible_facts` becomes a variable in a playbook: `ansible_eth1.ipv4.address` is `192.168.0.1`. These are facts about the Linux host (kernel interfaces), not about FRR's routing; for FRR's view you ask `vtysh`, as above.

```show
title: Facts flow back into the cache
text: "Simulated. Watch the setup module run on every router and its answers land in controller's facts/ folder."
tables:
  "controller: facts/":
    columns: [file, ansible_hostname, kernel]
    rows:
      - ["(empty)", "-", "-"]
simulate:
  - caption: "ansible routers -m setup: controller opens one SSH session per router and sends the setup module, five hosts at a time."
    send:
      - {path: [controller, sw1, r1], label: "setup module", color: "#1c7ed6"}
      - {path: [controller, sw1, r2], label: "setup module", color: "#1c7ed6"}
      - {path: [controller, sw1, r3], label: "setup module", color: "#1c7ed6"}
  - caption: "Each router runs it with its own Python and returns about 700 lines of JSON describing itself. setup only reads, so it reports changed false."
    send:
      - {path: [r1, sw1, controller], label: "facts (JSON)", color: "#2b8a3e"}
      - {path: [r2, sw1, controller], label: "facts (JSON)", color: "#2b8a3e"}
      - {path: [r3, sw1, controller], label: "facts (JSON)", color: "#2b8a3e"}
    ports: {r1:eth1: {text: "changed: false", tone: ok}, r2:eth1: {text: "changed: false", tone: ok}, r3:eth1: {text: "changed: false", tone: ok}}
  - caption: "With the jsonfile cache on, Ansible writes one file per router. Later runs and jq read them without logging in."
    tables:
      "controller: facts/":
        del: ["(empty)"]
        set:
          - [r1, r1, 6.8.0-151-generic]
          - [r2, r2, 6.8.0-151-generic]
          - [r3, r3, 6.8.0-151-generic]
```

<details class="deeper"><summary>Going deeper: how facts are gathered, and controlling the cost</summary>

`setup` reads the host the way an administrator would: `/etc/os-release` and similar files for the
distribution, `/proc` for memory and central processing unit (CPU) details, the kernel's interface list (through `ip` and `/sys/class/net`)
for addresses, and a few commands for the rest. It returns everything as `ansible_facts`, each key
also available with the `ansible_` prefix.

Three settings control what that costs:

- `gather_facts: false` on a play skips it entirely; right for plays that never use a fact.
- `gather_subset` limits it, for example to `network` or `!hardware`, so the slow parts are
  skipped.
- **Fact caching** with `gathering = smart` in `ansible.cfg` gathers only for hosts with no fresh
  cache entry. The cache is only as true as its age: a router whose interface changed an hour ago
  still has the old address in a day-long cache.

Network modules for devices without Python have their own fact modules (`cisco.ios.ios_facts`,
`junipernetworks.junos.junos_facts`), which query the device over its management interface and turn
the answers into the same kind of structured variables.

</details>

**Predict.** Without a cache, a playbook gathers facts again every time it runs. With three routers that takes a second. What would it cost with 2,000 devices, and what would you lose if the cache were a day old?

**Task 2.** Turn on Ansible's JSON file fact cache: add these lines under `[defaults]` in `/root/iac/ansible/ansible.cfg`, then gather facts from every router and look at what was saved:

```ini
fact_caching = jsonfile
fact_caching_connection = facts
fact_caching_timeout = 86400
```

```bash on:controller
ansible routers -m setup > /dev/null
ls -l facts
jq -r ".ansible_hostname, .ansible_kernel, .ansible_python_version, .ansible_memtotal_mb" facts/r2
```

```text
total 72
-rw-r--r--    1 root     root         20800 Dec  7 03:44 r1
-rw-r--r--    1 root     root         20800 Dec  7 03:44 r2
-rw-r--r--    1 root     root         20800 Dec  7 03:44 r3
r2
6.8.0-151-generic
3.12.11
15957
```

### What happened

The cache plug-in wrote one JSON file per host into `facts/` (`fact_caching_connection` is the folder), valid for a day (`fact_caching_timeout` in seconds). `jq` read `r2`'s file without logging in to `r2` at all. That is the second use of facts: an inventory of what is really out there. Notice that the memory figure, `15957` megabytes, is the whole virtual machine's: a container sees its host's kernel, so some facts describe the host, not the router. Always check that a fact means what you think before a template depends on it.

```quiz
question: "Why can jq read r2's facts after Task 2 without logging in to r2?"
choices:
  - text: "The JSON file cache saved one file per host in facts/ on the controller"
    correct: true
    why: "fact_caching_connection names the folder; the facts stay valid for fact_caching_timeout seconds."
  - text: "jq opens its own SSH session to r2"
    why: "jq only reads local JSON files; it has no idea r2 exists."
  - text: "r2 pushes its facts to the controller every minute"
    why: "Facts are gathered by the setup module when a play runs; nothing pushes them."
```

```quiz
question: "r2's facts report 15957 MB of memory. Why should you be careful before a template uses that value?"
choices:
  - text: "The router is a container, so the figure describes the whole virtual machine, not the router"
    correct: true
    why: "A container shares its host's kernel, so some facts describe the host; check what a fact means first."
  - text: "Facts are always a day old"
    why: "The cache may be up to a day old, but the problem here is what the number describes."
  - text: "Memory facts are in kilobytes, not megabytes"
    why: "The units are megabytes; the value is simply the host's."
```

## Implementation notes

- **Ansible on FRR here is Linux management.** The `pyite/frr` image is Alpine Linux with Python 3, so Ansible's ordinary SSH connection and modules work. On a router without Python (most commercial router operating systems), Ansible uses `ansible_connection: ansible.netcommon.network_cli`, sends CLI commands over SSH and parses the text, with a collection of modules per vendor (`cisco.ios`, `junipernetworks.junos`, `arista.eos`, `nokia.sros`). For FRR there is a small community collection, `frr.frr`, with `network_cli` support and a Border Gateway Protocol (BGP) module; it isn't installed here, because `ansible-core` plus SSH covers everything these labs do.
- **Versions.** `controller` runs `ansible-core` 2.17.0 (Alpine's package, under the General Public License v3), only the built-in `ansible.builtin` modules, and Python 3.12 on both ends.
- **The `netops` account** on each router has no password at all, only `controller`'s public key, and belongs to the `frrvty` group (may run `vtysh`) and the `frr` group (may read FRR's files). There is no `sudo`: Ansible never becomes root on a router in this series.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-inventory
```

## Security lens

- Whoever holds `controller`'s private key (`/root/.ssh/id_ed25519`) can change every router. An automation host is the most valuable machine in the network: guard it like a root password.
- Notice misuse: each router's SSH daemon logs every login; a `netops` login at a time no automation ran is an incident.
- Limit it: restrict the key on the router (`from="192.168.0.10"` in `authorized_keys`), keep SSH on the management network only (here `sshd` listens only on `eth1`), and give the account the least it needs (no `sudo` here).
- `ansible.cfg` and a cached fact file can hold secrets; keep both out of git, or encrypt secrets with `ansible-vault`.

## Further consideration

1. The inventory and the network can disagree. Which should win when they do, and how would you find out they disagree before a change rather than during one?
2. Ansible is push-based: `controller` reaches out to every router. Some tools are pull-based, with an agent on each device that fetches its configuration. What does each model need from the network, and which fails more gracefully when the management network is down?
3. Ad-hoc commands are not recorded anywhere by default. Should they be allowed in production at all? How would you keep the convenience but get an audit trail?
4. Facts describe the Linux host, and `vtysh` describes FRR. Which of the two would you trust to decide whether a router is ready for a change, and why?

## Reference

- [Ansible: How to build your inventory](https://docs.ansible.com/ansible/latest/inventory_guide/intro_inventory.html): groups, `ansible_host` and connection variables (Concepts, Part 1).
- [Ansible: Introduction to ad hoc commands](https://docs.ansible.com/ansible/latest/command_guide/intro_adhoc.html): `-m`, `-a`, `-o`, `command` versus `shell` (Part 2).
- [Ansible: Discovering variables: facts and magic variables](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_vars_facts.html): facts and fact caching (Part 2).
- [Ansible `jsonfile` cache plug-in](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/jsonfile_cache.html): `fact_caching_connection` and `fact_caching_timeout` (Task 2).
- [Ansible: Connection methods and details](https://docs.ansible.com/ansible/latest/inventory_guide/connection_details.html) and [ssh connection plug-in](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/ssh_connection.html): `ControlPersist`, `pipelining` (Concepts, Going deeper).
- [Ansible ssh connection plug-in](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/ssh_connection.html): `ssh_args` default `-C -o ControlMaster=auto -o ControlPersist=60s`, `pipelining` off by default, `ssh_transfer_method` sftp then scp (Going deeper).
- [Ansible: Using variables, variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): the 22-level precedence list, extra vars (`-e`) always win (Going deeper).
- [Ansible: Network platform options](https://docs.ansible.com/ansible/latest/network/user_guide/platform_index.html): `network_cli` for devices without Python (Implementation notes).
- [OpenTofu documentation](https://opentofu.org/docs/): what OpenTofu is (Concepts; labs 5 to 7).
