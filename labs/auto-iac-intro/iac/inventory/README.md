# Inventory, ad-hoc commands and facts

## Introduction

**Where this lab starts.** The reading `auto-iac-primer` told where infrastructure as code came from:
write down how your systems should be set up, and let a program make them match. This module uses two
such programs, Ansible for router configuration and OpenTofu for Domain Name System (DNS) records. This
lab is the first hands-on step, with Ansible.

**The problem this lab solves.** Before a tool can change a single router, it needs two answers: which
machines exist, and how to reach each one. A person keeps that in their head ("r3 is the one at `.3`, log
in as `netops`"). A program needs it written down. Ansible's answer is the **inventory**, a file of hosts
in groups, with the connection details for each. Once it exists, one command can run on every router at
once, and that is the first thing this lab does.

**Ansible's design.** Ansible installs nothing of its own on the machines it manages: it logs in over
Secure Shell (SSH) with the operating system's own accounts, as a person would
([Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html)).
When Red Hat announced on October 16, 2015 that it would acquire the company behind Ansible, the
announcement pointed to "Ansible's simple and agentless approach" ([Red Hat, 2015](https://www.redhat.com/en/about/press-releases/red-hat-acquire-it-automation-and-devops-leader-ansible)).
"Why no agent?" under Concepts explains what that buys and what it costs.

**Where it's used today.** The same inventory and the same kind of command reach routers from many
vendors. Ansible's documentation lists the network platforms it manages, among them Arista, Cisco and
Juniper devices and FRRouting (FRR), the routing software of this lab's routers, each with the
connection types it offers, such as its command line over SSH
([Ansible: Network platform options](https://docs.ansible.com/ansible/latest/network/user_guide/platform_index.html)).

**Where this lab fits.** It is the first of the seven labs of the `auto-iac` series, in the module
"Ansible and OpenTofu, first steps", right after the reading `auto-iac-primer`. The next lab,
`auto-iac-templates`, uses this inventory to render and push each router's configuration, and
`auto-iac-tofu-basics` brings in OpenTofu.

## Before you start

- `auto-reading-config-as-code`: why configuration belongs in files under version control, and what drift is.
- `auto-config-as-code-frr`: a hand-made pipeline (`diff.sh`, `deploy.sh`) that pushes intent to one FRR router over Secure Shell (SSH). This series replaces those home-made scripts with the two tools most teams use.

You also need to know how to log in over SSH with a key pair instead of a password, how to edit a text file in a Linux shell, and how an address with its prefix length, such as the ones in the table below, is read.

## Scenario

You have joined the network team as its first automation engineer. The team runs three FRR routers, `r1`, `r2` and `r3`, and a DNS server, `ns1`. Today every change is typed by hand into each router. Over this series you will move all of it into code on one machine, `controller`. Router configuration moves to **Ansible**, and DNS records move to **OpenTofu**. Finally, a pipeline checks every change before and after it lands.

Every node has a port on a separate management network, `192.168.0.0/24`, through switch `sw1`. That network is never routed: it exists so `controller` can log in to the routers even when their routing is broken. The routers start with nothing configured but their hostname. In this lab you teach Ansible which routers exist and how to reach them.

| Node | Role | Management address (`eth1`) | Loopback |
|---|---|---|---|
| `controller` | automation host: Ansible 2.17, OpenTofu 1.7 | `192.168.0.10/24` | — |
| `ns1` | DNS server for `lab.example` (BIND) | `192.168.0.53/24` | — |
| `sw1` | management switch (Linux bridge) | — | — |
| `r1` | FRR router | `192.168.0.1/24` | `10.255.0.1/32` (from lab 2) |
| `r2` | FRR router | `192.168.0.2/24` | `10.255.0.2/32` (from lab 2) |
| `r3` | FRR router | `192.168.0.3/24` | `10.255.0.3/32` (from lab 2) |

In this module, the **fabric** is the three routers and the links between them. Its links `r1–r2` (`10.0.1.0/31`), `r2–r3` (`10.0.2.0/31`) and `r1–r3` (`10.0.3.0/31`) are cabled but unaddressed: Ansible configures them in the next lab.

## Concepts for this lab

### Infrastructure as code

**Infrastructure as code** means the state you want your network to be in is written down in text files, and a program makes the network match them. The files go in version control (git), so every change has an author, a reason and a review, and you can always answer "what changed last Tuesday?". Compare that with the 3 a.m. hand edit in `auto-config-as-code-frr`: nobody could say what the router should look like, only what it looked like now.

This series uses two tools, and they split the work between them:

- **Ansible** logs in to machines and makes them match a description: files, packages, services, router configuration. It needs nothing installed on the managed machine except SSH and Python. For network devices without Python, it has network modules that speak the device's command line instead.
- **Terraform**, and its open-source fork **OpenTofu**, manage objects behind an Application Programming Interface (API): cloud servers, DNS records, load balancers. They keep a record (the *state*) of every object they created, so they can tell you exactly what a change will add, modify or delete before it does. Labs 5 to 7 cover OpenTofu.

### How Ansible reaches a router

Ansible is *agentless*: there is no Ansible daemon on `r1`. For each task it does five things:

1. It opens an SSH session as the `netops` account, with `controller`'s key.
2. It copies a small Python program, called a **module**, to a temporary directory.
3. It runs the module with the router's own Python.
4. It reads the result the module prints, in JavaScript Object Notation (JSON).
5. It deletes the program.

The same SSH session is reused for the next task, which is why a second command to the same host is fast.

**Why no agent?** An agent is one more program to install, update and keep running on every machine,
and it has to be there before the first run can happen. Ansible's own introduction names
the gain as "Low maintenance overhead by avoiding the installation of additional software across IT
infrastructure", and says it is "decentralized, using SSH with existing OS credentials", meaning the operating system's own accounts ([Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html)).

The trade-off is in the steps above. Every task pays for copying its module over SSH and starting Python,
which is why the session is reused (and why the fold below describes a faster mode). And the router must
accept SSH logins from the controller and have Python, so the account and
key the controller uses are now the keys to every router, as the Security lens below says.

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

`all` contains every host. `routers` is a group you define. A host can be in many groups (`routers`, `site_a`, `frr`). A command can target a host, a group, or a pattern such as `routers:!r3`. Variables that start with `ansible_` are **connection variables**: `ansible_host` (where to connect), `ansible_user` (as whom), `ansible_port`. Settings that apply to every host live in `ansible.cfg`, which Ansible reads from the directory you run it in.

### Ad-hoc commands, modules and facts

An **ad-hoc command** runs one module on a set of hosts, without writing a playbook (a file of tasks; the next lab writes the first one): `ansible <pattern> -m <module> -a '<arguments>'`. It is the automation equivalent of logging in to every router and typing one line. Three modules cover most ad-hoc use:

| Module | What it does | When to use it |
|---|---|---|
| `ping` | logs in and runs Python; answers `pong` | "can Ansible manage this host at all?" |
| `command` (the default) | runs a program directly, no shell | one command, no pipes or `*` |
| `shell` | runs a line through `/bin/sh` | you need `|`, `>`, `&&` |

**Facts** are what the `setup` module learns about a host: its operating system, interfaces and addresses, memory, Python version, about 700 lines of JSON for one router here. Playbooks gather facts at the start of a play by default, so templates and conditions can use them (`{{ ansible_eth1.ipv4.address }}`). A **fact cache** keeps them on disk between runs. The next play doesn't have to log in to learn them again, and you get a snapshot of every router that you can search with `jq`.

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
text: "Live: SSH on Transmission Control Protocol (TCP) port 22, on controller's management port. Every ansible command opens one session per router, in parallel."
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

Read the `r1` result field by field. `SUCCESS` means the module ran and did not fail. `changed: false` means it changed nothing on the host: every module reports this, and later labs depend on it. `discovered_interpreter_python` is the Python that Ansible found and will use on `r1` from now on.

`r2` is not an error: Ansible simply has no such host, so it does nothing, which is exactly the danger of an out-of-date inventory.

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

`ping` is not an Internet Control Message Protocol (ICMP) ping. It proves the whole management path works: SSH login with the key, the `netops` account, and running Python.

Ansible keeps two kinds of failure apart. `UNREACHABLE` means it never got to run the module (network, SSH or login), and `FAILED` means the module ran and reported an error. A wrapper script, like the pipeline in lab 7, should stop on both. The fixes differ, though: one is in your management network, the other in your change.

Step through the two kinds of failure, one run each:

```show
title: UNREACHABLE and FAILED are different failures
text: "Two runs that both go wrong, at different stages. Read what Ansible prints for each."
simplifies: "The ssh error message is shortened (…). The FAILED runs use the command module: false is a program that only exits 1."
scene: {type: terminal, host: "root@controller: /root/iac/ansible", prompt: "#", from: "auto-iac-inventory run, ansible-core 2.17.0 on pyite/host"}
simulate:
  - caption: "Nothing answers on 192.168.0.9, so SSH can't connect and the task's code (the module) never runs: UNREACHABLE. The fault is in the management network or the login."
    run:
      cmd: ansible all -i 192.168.0.9, -m ping
      out: |
        192.168.0.9 | UNREACHABLE! => {
            "changed": false,
            "msg": "Failed to connect to the host via ssh: … port 22: Host is unreachable",
            "unreachable": true
        }
      hl: {"UNREACHABLE!": bad, "Host is unreachable": bad}
  - caption: "r2 is reachable: Ansible logs in and runs the command. The command exits 1, so the result is FAILED. The fault is in what you asked r2 to do."
    run:
      cmd: ansible r2 -a false
      out: |
        r2 | FAILED | rc=1 >>
        non-zero return code
      hl: {"FAILED | rc=1": bad}
  - caption: "A command r2's router CLI doesn't know fails the same way: the module ran, vtysh answered, and the exit code says it failed."
    run:
      cmd: ansible r2 -a "vtysh -c 'show nosuch'"
      out: |
        r2 | FAILED | rc=1 >>
        % Unknown command: show nosuchnon-zero return code
      hl: {"% Unknown command: show nosuch": bad}
```

The inventory is also documentation: `ansible-inventory --host r2` shows every variable Ansible will use for `r2`, merged from every source. When a playbook does something surprising to one router, that is the first place to look.

> **Think about it:** a real network has hundreds of devices, and they come and go. Ansible can read a *dynamic* inventory from a source of truth such as the NetBox database instead of a file. What would you gain, and what new way could things fail?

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

Three things to notice. The hosts answer in a different order each time, because Ansible works on up to five hosts at once (`-f` changes that number). `rc=0` is the program's exit code.

And every `command` result says `CHANGED`: Ansible can't know whether an arbitrary program changed anything, so it assumes it did. That one word is the seed of lab 3.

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

`setup` reports `changed: false`, because it only reads. Every key under `ansible_facts` becomes a variable in a playbook: `ansible_eth1.ipv4.address` is `192.168.0.1`. These are facts about the Linux host (kernel interfaces), not about FRR's routing; for FRR's view you ask its own shell, `vtysh`, as above.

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

```show
title: What the fact cache holds
text: "Task 2's facts/ folder on controller, as a tree: one file per router, and in each file the keys of ansible_facts. Step through it."
simplifies: "4 of the 108 keys in r2's file, with the values jq printed in Task 2; r1 and r3 are folded."
scene:
  type: tree
  from: "auto-iac-inventory: Task 2 output below; key count from jq keys on a run (Ansible 2.17.0)"
  nodes:
    - {id: facts, label: facts/}
    - {id: f1, parent: facts, label: r1, hidden: true}
    - {id: f2, parent: facts, label: r2, hidden: true}
    - {id: hn, parent: f2, label: ansible_hostname, hidden: true}
    - {id: kn, parent: f2, label: ansible_kernel, hidden: true}
    - {id: py, parent: f2, label: ansible_python_version, hidden: true}
    - {id: mem, parent: f2, label: ansible_memtotal_mb, hidden: true}
    - {id: f3, parent: facts, label: r3, hidden: true}
simulate:
  - caption: "Before Task 2 there is no cache: every run gathers facts again over SSH."
    mark: {facts: {text: empty, tone: muted}}
  - caption: "ansible routers -m setup with the jsonfile cache on: Ansible writes one file per router, named after the host."
    add: [f1, f2, f3]
    mark: {facts: null, f1: "20800 bytes", f2: "20800 bytes", f3: "20800 bytes"}
  - caption: "Each file is one JSON object: r2's has 108 keys, each a fact a playbook can use as a variable."
    add: [hn, kn, py, mem]
    mark: {f2: {text: 108 keys, tone: info}}
  - caption: "jq reads them without logging in to r2. The memory figure is the whole VM's: a container sees its host's kernel."
    mark: {hn: {text: r2, tone: ok}, kn: {text: 6.8.0-151-generic, tone: ok}, py: {text: 3.12.14, tone: ok}, mem: {text: "15957", tone: warn}}
```

**Predict.** Without a cache, a playbook gathers facts again every time it runs. With three routers that takes a second. What would it cost with 2,000 devices, and what would you lose if the cache were a day old?

**Task 2.** Turn on Ansible's JSON file fact cache: add these lines under `[defaults]` in `/root/iac/ansible/ansible.cfg`, and the `[jsonfile_cache]` section at the end of the file, then gather facts from every router and look at what was saved:

```ini
fact_caching = jsonfile
fact_caching_connection = facts
fact_caching_timeout = 86400
```

```ini
[jsonfile_cache]
persist_metadata = False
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
3.12.14
15957
```

### What happened

The cache plug-in wrote one JSON file per host into `facts/` (`fact_caching_connection` is the folder), valid for a day (`fact_caching_timeout` in seconds). `jq` read `r2`'s file without logging in to `r2` at all. That is the second use of facts: an inventory of what is really out there. `persist_metadata = False` keeps each file plain: since ansible-core 2.19 the cache also stores internal metadata, such as deprecation notices, and this lab's trial found each file then named `s1_r2` with the facts wrapped in one JSON string under `__payload__`, which `jq` can't read directly. The option, new in ansible-core 2.22, restores the earlier file name and format.

Notice that the memory figure, `15957` megabytes, is the whole virtual machine's: a container sees its host's kernel, so some facts describe the host, not the router. Always check that a fact means what you think before a template depends on it.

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

- **Ansible on FRR here is Linux management.** The `pyite/frr` image is Alpine Linux with Python 3, so Ansible's ordinary SSH connection and modules work. Most commercial router operating systems have no Python. There, Ansible uses `ansible_connection: ansible.netcommon.network_cli`: it sends CLI commands over SSH and parses the text. Each vendor has its own collection of modules (`cisco.ios`, `junipernetworks.junos`, `arista.eos`, `nokia.sros`). For FRR there is a small community collection, `frr.frr`, with `network_cli` support and a Border Gateway Protocol (BGP) module. It isn't installed here, because `ansible-core` plus SSH covers everything these labs do.
- **Versions.** `controller` runs `ansible-core` 2.17.0 (Alpine's package, under the General Public License v3), only the built-in `ansible.builtin` modules, and Python 3.12 on both ends.
- **The `netops` account** on each router has no password at all, only `controller`'s public key. It belongs to the `frrvty` group (may run `vtysh`) and the `frr` group (may read FRR's files). There is no `sudo`: Ansible never becomes root on a router in this series.

## Summary

- Infrastructure as code writes the state you want down in text files under version control, and a program makes the network match them.
- Ansible is agentless. For each task it logs in over SSH, copies a module, runs it with the router's own Python, reads the result and deletes the program.
- The inventory says which hosts exist and how to connect to each one. Ansible does nothing on a host the inventory doesn't list.
- The ping module proves the whole management path: SSH login with the key, the account, and running Python.
- Unreachable means Ansible never got to run the module. Failed means the module ran and reported an error.
- An ad-hoc command runs one module on many hosts. Every result of the command module says changed, because Ansible can't know whether an arbitrary program changed anything.
- You listed three routers in the inventory, reached them all, and saved their facts in a cache that can be read without logging in.
- Facts from a container can describe its host machine, and a cached fact is only as true as its age.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Infrastructure as code | the wanted state of the network written in text files that a program applies | Infrastructure as code |
| Agentless | no Ansible daemon runs on the managed machine | How Ansible reaches a router |
| Module | a small Python program that Ansible copies to the host and runs there | How Ansible reaches a router |
| Inventory | Ansible's list of machines, sorted into groups | The inventory |
| Group | a named set of hosts that a command can target; a host can be in many | The inventory |
| Connection variables | the variables that say where to connect and as whom | The inventory |
| Ad-hoc command | one module run on a set of hosts without a playbook | Ad-hoc commands, modules and facts |
| Facts | what the setup module learns about a host, such as its interfaces and memory | Ad-hoc commands, modules and facts |
| Fact cache | facts kept on disk between runs | Ad-hoc commands, modules and facts |
| Unreachable | Ansible never got to run the module: network, SSH or login | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-inventory
```

## Security lens

- Whoever holds `controller`'s private key (`/root/.ssh/id_ed25519`) can change every router. An automation host is the most valuable machine in the network: guard it like a root password.
- Notice misuse: each router's SSH daemon logs every login; a `netops` login at a time no automation ran is an incident.
- Limit it. Restrict the key on the router (`from="192.168.0.10"` in `authorized_keys`). Keep SSH on the management network only (here `sshd` listens only on `eth1`). Give the account the least it needs (no `sudo` here).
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
- [Ansible `jsonfile` cache plug-in](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/jsonfile_cache.html): `fact_caching_connection` and `fact_caching_timeout`, and `persist_metadata` in its `[jsonfile_cache]` section (Task 2).
- [ansible-core 2.22 changelog](https://github.com/ansible/ansible/blob/stable-2.22/changelogs/CHANGELOG-v2.22.rst): the jsonfile cache's `persist_metadata` option, which restores the file name and format used before ansible-core 2.19 (Task 2).
- [Ansible: Connection methods and details](https://docs.ansible.com/ansible/latest/inventory_guide/connection_details.html): how Ansible connects to hosts (Concepts).
- [Ansible ssh connection plug-in](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/ssh_connection.html): `ssh_args` default `-C -o ControlMaster=auto -o ControlPersist=60s`, `pipelining` off by default, `ssh_transfer_method` sftp then scp (Going deeper).
- [Ansible: Using variables, variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): the 22-level precedence list, extra vars (`-e`) always win (Going deeper).
- [Ansible: Network platform options](https://docs.ansible.com/ansible/latest/network/user_guide/platform_index.html): `network_cli` for devices without Python (Implementation notes); network platforms of many vendors, among them Arista, Cisco, Juniper and FRR, with their connection types (Introduction).
- [OpenTofu documentation](https://opentofu.org/docs/): what OpenTofu is (Concepts; labs 5 to 7).
- [Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): agentless, "Low maintenance overhead by avoiding the installation of additional software across IT infrastructure"; "decentralized, using SSH with existing OS credentials" (Introduction; Concepts, why no agent).
- Red Hat, ["Red Hat to Acquire IT Automation and DevOps Leader Ansible"](https://www.redhat.com/en/about/press-releases/red-hat-acquire-it-automation-and-devops-leader-ansible), press release, October 16, 2015: "Ansible's simple and agentless approach" (Introduction).
