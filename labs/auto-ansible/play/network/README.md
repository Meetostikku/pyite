# The same change on FRR and SR Linux, through their collections

## Introduction

**Where we are.** `ans-primer` tells Ansible's story and explains why network modules run on the control node;
the labs from `ans-play-linux-hosts` to `ans-play-testing` built and tested a project for two web servers. This
last lab of the series turns to the two routers.

**The problem: one standard, two kinds of router.** A network team wants the same rule on every router, but
routers from different vendors are managed in different ways: one through a command line over Secure Shell
(SSH), another through an application programming interface (API). A router usually can't run Ansible's Python
modules either. So Ansible runs network modules on the control node, and each vendor's **collection** knows how
to talk to its own devices (Ansible docs, "How network automation is different"). The collection index in
Ansible's documentation lists collections under network vendors' names such as Cisco, Arista and Juniper
Networks ([Collection index](https://docs.ansible.com/ansible/latest/collections/index.html)).

**Where this lab fits.** This is the fifth and last lab of the series `ans-play` in the module `auto-ansible`,
after `ans-play-testing`; `ans-troubleshooting` follows. It makes one Border Gateway Protocol (BGP) change on a
FRRouting (FRR) router and an SR Linux router from the same data, and compares it with the template push of
`auto-iac-templates`.

## Before you start

- `ans-play-testing`: post-checks with `assert`, and the project as it now stands, with the routers' passwords in a vault.
- `auto-iac-templates` and `auto-iac-roles`: rendering a whole FRR configuration from data and a template, and applying it with `frr-reload.py`. This lab does a change the other way, and compares the two.
- `py-net-ssh` and `py-net-api` are useful background: the same two routers' Secure Shell (SSH) login and SR Linux's JavaScript Object Notation remote procedure call (JSON-RPC) interface, driven from Python.

The lab assumes you know Border Gateway Protocol (BGP) basics: a session between two neighbors in different autonomous systems, the prefixes each announces to the other, and a policy that accepts or rejects them on the way in.

## Scenario

The network team has a peering standard: every external BGP (eBGP) session between two autonomous systems (AS) has a **description** naming the peer, and a **limit** on the number of prefixes it accepts from that peer, 100 here. A limit protects a router from a peer that suddenly sends far more routes than agreed, by mistake or not.

The two routers, `r1` and `srl1`, run different operating systems. `r1` is FRRouting (FRR), managed over SSH; `srl1` is Nokia SR Linux, managed over its JSON-RPC interface, which runs over the Hypertext Transfer Protocol (HTTP). Today neither session has a description or a limit. In this lab one playbook brings both into line, from the same data, each through its vendor's collection.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `ctl` | Debian 13, ansible-core 2.19, `frr.frr` 2.0.2, `nokia.srlinux` 1.1.1 | the Ansible control node | `eth1` `192.168.0.10/24` |
| `r1` | FRR 10.4, AS65001 | router; SSH to `vtysh` for the account `ansible` | `eth1` `192.168.0.1/24`, `eth2` `10.0.1.0/31`, `lo` `10.255.0.1/32` |
| `srl1` | Nokia SR Linux 25.10, AS65002 | router; JSON-RPC over HTTP on its management port | `e1-1` `192.168.0.2/24`, `e1-2` `10.0.1.1/31`, `system0` `10.255.0.2/32` |
| `srv1`, `srv2` | Debian 13, nginx | the web servers from the earlier labs | `192.168.0.21`, `192.168.0.22` |

`r1` and `srl1` run eBGP over `r1–srl1` and each announces its loopback. **Tests** → *BGP on r1* and *BGP on srl1* show the session from each side. The routers' passwords are in `group_vars/routers/vault.yml`, encrypted under the vault ID `net` (`ans-play-vault`).

## Concepts for this lab

### Network modules run on the control node

A Linux server has Python, so Ansible copies a module there and runs it (`ans-play-linux-hosts`). A router usually can't run Ansible's Python modules, or shouldn't. So a network module **runs on `ctl`** and talks to the router over the router's own management interface: a command line over SSH, or an application programming interface (API) over HTTP (Ansible docs, "How network automation is different").

The **connection plugin** decides how, set per group with `ansible_connection`:

| Connection | How it talks | Used here for |
|---|---|---|
| `ansible.netcommon.network_cli` | logs in over SSH and types commands into the router's command line, reading its prompts | `r1`: the account `ansible` logs in straight into `vtysh`, FRR's shell |
| `ansible.netcommon.httpapi` | sends requests to the router's web API, over HTTP or Hypertext Transfer Protocol Secure (HTTPS) | `srl1`: JSON-RPC requests to SR Linux's management server |

`ansible_network_os` tells the connection which kind of device is at the other end, so it knows the prompts, the error messages and the API's format: `frr.frr.frr` and `nokia.srlinux.srlinux`. Both connections stay open for the whole play, so a play's tasks don't each log in again.

What travels over srl1's connection is worth a closer look. JSON-RPC is a small, published protocol. Version 2.0 calls itself a "stateless, light-weight remote procedure call (RPC) protocol" that is "transport agnostic", so the same messages can travel over HTTP or anything else ([JSON-RPC 2.0 Specification](https://www.jsonrpc.org/specification)). Each request names a method and its parameters and carries an id, which the reply repeats, so the client can match every answer to its question. So where network_cli reads prompts and screen text, httpapi exchanges structured requests and structured answers.

### Two collections, two styles

`frr.frr.frr_bgp` takes a **structured description** of the BGP configuration, the AS, neighbors and address families as YAML (YAML Ain't Markup Language) keys, reads `r1`'s running configuration, and sends `vtysh` only the commands that are missing. With `operation: merge` it adds what the task describes and leaves everything else in `router bgp` alone.

`nokia.srlinux.config` takes **paths** in SR Linux's data model, written the way SR Linux's own command line and its YANG (Yet Another Next Generation) data model name things: `/network-instance[name=default]/protocols/bgp/neighbor[peer-address=10.0.1.0]`. An `update` sets the values under that path and leaves the rest. The module compares before it commits, so it reports `changed` only when something differs, and it supports check mode and diff (SR Linux Ansible collection docs).

Both styles change one part of a router's configuration and leave the rest alone. Ansible's guide to network resource modules describes the approach, with interfaces and Virtual Local Area Network (VLAN) settings as its examples: "Network devices separate configuration into sections (such as interfaces and VLANs) that apply to a network service", resource modules let you manage each section, each *resource*, on its own, and they "simplify and standardize how you manage different network devices" ([Ansible docs, Network resource modules](https://docs.ansible.com/ansible/latest/network/user_guide/network_resource_modules.html)).

The guide's states range from gentle to drastic. Merged "merges the on-device configuration with the provided configuration"; overridden replaces the whole resource, and the guide warns: "Use caution with this state as you could remove your access to the device." This lab uses only the gentle end.

SR Linux's paths come from its data model, written in YANG. Request for Comments (RFC) 6020 defines YANG as "a data modeling language used to model configuration and state data" ([RFC 6020, Abstract](https://www.rfc-editor.org/rfc/rfc6020.html)). Configuration and state, side by side, is the distinction Part 1 uses: what you told the router, and what it is actually doing.

<details class="deeper"><summary>Going deeper: where JSON-RPC and YANG came from</summary>

- **JSON-RPC.** Version 2.0 is maintained by the JSON-RPC Working Group, with an origin date of 2010-03-26 ([JSON-RPC 2.0 Specification](https://www.jsonrpc.org/specification)).
- **YANG.** It was published as RFC 6020 in October 2010, edited by M. Bjorklund of Tail-f Systems ([RFC 6020, Abstract](https://www.rfc-editor.org/rfc/rfc6020.html)).

</details>

### Prefix limits on the two systems

The standard says "at most 100 prefixes from each peer". The two systems count differently, so it matters which setting you pick:

| | FRR `neighbor … maximum-prefix 100` | SR Linux `prefix-limit-accepted` / `prefix-limit-received` |
|---|---|---|
| counts | prefixes accepted after the inbound policy, unless `force` is given (FRR docs, "BGP") | `accepted`: after the import policy; `received`: before it (SR Linux 25.10 docs) |
| when exceeded | the session is torn down | the session is torn down, unless `prevent-teardown` is set |
| warning | a log message at a threshold, 75 % by default | a log message at a threshold, 90 % by default |

So the like-for-like setting on SR Linux is `prefix-limit-accepted`: both count what passed the policy. SR Linux allows only one of the two per address family.

The lab's peering standard follows RFC 7454, "BGP Operations and Security", which says: "It is RECOMMENDED to configure a limit on the number of routes to be accepted from a peer." For a peer it recommends a limit below the number of routes in the Internet, so the session shuts down "if the peer suddenly advertises the full table"; for an upstream that sends full routing, a limit above it, still useful "to protect the network (and in particular, the routers' memory)" ([RFC 7454 §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)).

The two thresholds in the table above are in the RFC too: "Some vendors propose mechanisms to have two thresholds", the lower one only logging, so a team can adjust its limits from what it observes.

When a limit tears a session down, the other side is told why. RFC 4486 defines subcodes for the BGP Cease notification, the message that closes a session. Subcode 1 is "Maximum Number of Prefixes Reached", and it may carry the address family and the limit that was exceeded ([RFC 4486 §3–4](https://www.rfc-editor.org/rfc/rfc4486.html#section-3)). The RFC's motivation is to give "more information to aid network operators in correlating network events and diagnosing BGP peering issues": the peer's operator reads that reason in their own logs.

<details class="deeper"><summary>Going deeper: where the two BGP RFCs came from</summary>

- **BGP Operations and Security.** RFC 7454 was published in February 2015 as Best Current Practice (BCP) 194 by Jerome Durand of Cisco Systems, Ivan Pepelnjak and Gert Doering ([RFC 7454](https://www.rfc-editor.org/rfc/rfc7454.html)).
- **Cease subcodes.** RFC 4486 is of April 2006, by Enke Chen of Cisco Systems and Vincent Gillet of France Telecom ([RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html)).

</details>

## Part 1 — Reaching each router

### The idea

Before changing anything, prove both connections work with a read-only play: ask each router what it runs. `frr.frr.frr_facts` gathers FRR's facts through `network_cli`; `nokia.srlinux.get` reads a path from SR Linux's **state** datastore, which holds what the router is doing now, not only what was configured.

```show
title: "network_cli to r1, httpapi to srl1"
text: "Step through facts.yml: two connections, both opened by ctl, both running on ctl."
simplifies: "Each session is drawn as a request and a reply; SSH's handshake and the HTTP login take several packets."
simulate:
  - caption: "The FRR play: network_cli opens one SSH session to r1 as ansible. Its login shell is vtysh, so it lands at r1's FRR prompt."
    send: [{path: [ctl, sw1, r1], label: "SSH login → vtysh", color: "#1c7ed6"}]
  - caption: "frr_facts, running on ctl, types show commands into that session and reads the output, here show version."
    send: [{path: [ctl, sw1, r1], label: "show version", color: "#e8590c"}, {path: [r1, sw1, ctl], label: "FRRouting 10.4.1 …", color: "#2b8a3e", at: 0.9}]
  - caption: "The SR Linux play: httpapi sends a JSON-RPC get request to srl1's management server, over HTTP on port 80, with admin's password."
    send: [{path: [ctl, sw1, srl1], label: "POST /jsonrpc get", color: "#e8590c"}]
  - caption: "srl1 answers with JSON from its state datastore: /system/information, including the software version."
    send: [{path: [srl1, sw1, ctl], label: "result: version v25.10.1", color: "#2b8a3e"}]
```

```show
title: "r1's management port, live"
text: "Run facts.yml while this card is live: ctl's SSH session to r1 crosses this link."
live:
  link: r1:eth1
  filter: SSH
```

```show
title: "srl1's management port, live"
text: "Run facts.yml while this card is live: ctl's JSON-RPC requests to srl1 cross this link, as HTTP."
live:
  link: srl1:e1-1
  filter: HTTP
```

**Predict.** `facts.yml` sets `gather_facts: false` in both plays, but the FRR play still prints `ansible_net_version`. Where does that fact come from?

**Task 1.** Tell Ansible how to reach each kind of router, and write `facts.yml`:

```bash on:ctl
cd /root/ans
cat > group_vars/frr/main.yml <<'YAML'
---
# FRR: the frr.frr collection logs in over SSH and talks to vtysh (network_cli)
ansible_connection: ansible.netcommon.network_cli
ansible_network_os: frr.frr.frr
ansible_user: ansible
ansible_password: "{{ vault_frr_password }}"
YAML
cat > group_vars/srl/main.yml <<'YAML'
---
# SR Linux: the nokia.srlinux collection sends JSON-RPC requests over HTTP (httpapi)
ansible_connection: ansible.netcommon.httpapi
ansible_network_os: nokia.srlinux.srlinux
ansible_user: admin
ansible_password: "{{ vault_srl_password }}"
ansible_httpapi_use_ssl: false    # lab only: JSON-RPC over plain HTTP on the management LAN (Security lens)
YAML
cat > facts.yml <<'YAML'
---
# facts.yml: ask each router what it runs, each through its own collection
- name: What FRR runs
  hosts: frr
  gather_facts: false
  tasks:
    - name: Read FRR's facts
      frr.frr.frr_facts:
        gather_subset: default

    - name: Say what it runs
      ansible.builtin.debug:
        msg: "{{ inventory_hostname }} runs FRRouting {{ ansible_net_version }}"

- name: What SR Linux runs
  hosts: srl
  gather_facts: false
  tasks:
    - name: Read the system information from the state datastore
      nokia.srlinux.get:
        paths:
          - path: /system/information
            datastore: state
      register: info

    - name: Say what it runs
      ansible.builtin.debug:
        msg: "{{ inventory_hostname }} runs SR Linux {{ info.result[0].version }}"
YAML
ansible-playbook facts.yml
```

| Line | What it does |
|---|---|
| `group_vars/frr/`, `group_vars/srl/` | the inventory's groups for each kind of router, so each gets its own connection settings |
| `ansible_password: "{{ vault_frr_password }}"` | the password from the vault, decrypted at run time |
| `ansible_httpapi_use_ssl: false` | plain HTTP. SR Linux's JSON-RPC server here listens for HTTP on the management network |
| `gather_facts: false` | skips Ansible's Linux fact gathering, which would try to run Python on the router |
| `gather_subset: default` | FRR's basic facts, among them the version |
| `datastore: state` | read what the router is doing now; `running` would be its configuration |
| `info.result[0].version` | the module returns one result per path; the first is `/system/information` |

The management LAN (local area network) here is the lab's own; the Security lens says what a real one needs.

### What happened

```text
TASK [Say what it runs] ********************************************************
ok: [r1] => {
    "msg": "r1 runs FRRouting 10.4.1_git"
}
...
TASK [Say what it runs] ********************************************************
ok: [srl1] => {
    "msg": "srl1 runs SR Linux v25.10.1-399-g90c1dbe35ef"
}
```

Both connections work, and both modules ran on `ctl`. The Predict: `frr_facts` *returns* facts, under `ansible_facts`, and Ansible adds them to the host's variables, so the next task can use `ansible_net_version`. `gather_facts: false` only turned off the automatic Linux facts at the start of the play.

You may see a warning that `ansible-pylibssh` isn't installed and `network_cli` falls back to Paramiko, a Python SSH library. Both work; the Implementation notes say more.

```quiz
question: "Where does the code of frr.frr.frr_facts run during facts.yml?"
choices:
  - text: "On ctl: network modules run on the control node and talk to r1 through the network_cli connection"
    correct: true
    why: "Only the commands go to r1, typed into its vtysh session; the module's Python stays on ctl."
  - text: "On r1, copied there over SSH like a server module"
    why: "That is how ansible.builtin modules reach Linux servers; network modules don't copy anything to the router."
  - text: "Half on each, split by the connection plugin"
    why: "The connection plugin only carries commands and output; all the module's logic is on ctl."
```

## Part 2 — One standard, two collections

### The idea

The standard becomes **data**, one entry per peer, in `host_vars/`: the peer's address and AS, its name for the description, and the limit. One play per platform turns the same data into that platform's configuration:

| Data | FRR, through `frr.frr.frr_bgp` | SR Linux, through `nokia.srlinux.config` |
|---|---|---|
| `name: srl1` | `neighbor 10.0.1.1 description srl1` | `neighbor 10.0.1.0 { description r1 }` |
| `max_prefixes: 100` | `address-family ipv4 unicast` → `neighbor 10.0.1.1 maximum-prefix 100` | `afi-safi ipv4-unicast { ipv4-unicast { prefix-limit-accepted { max-received-routes 100 } } }` |

Neither play replaces the routers' whole configuration. Each one adds exactly the standard, and leaves the sessions, the policies and everything else as they are. That is the difference from `auto-iac-templates`, where a template rendered the whole FRR configuration and `frr-reload.py` made the router match it.

```show
title: "network.yml, first run and second"
text: "Step through both routers getting the standard, then a second run."
simplifies: "Each module's read of the current configuration and its write are drawn as one frame each way."
tables:
  "the peering standard":
    columns: [router, description, limit, "run 1", "run 2"]
    rows:
      - [r1, "(none)", "(none)", "", ""]
      - [srl1, "(none)", "(none)", "", ""]
simulate:
  - caption: "frr_bgp reads r1's running BGP configuration over the network_cli session and finds no description and no maximum-prefix for 10.0.1.1."
    send: [{path: [ctl, sw1, r1], label: "read running config", color: "#1c7ed6"}]
  - caption: "It types only the missing commands in vtysh's configuration mode. The session stays up: neither command resets it."
    send: [{path: [ctl, sw1, r1], label: "description, maximum-prefix", color: "#e8590c"}]
    tables: {"the peering standard": {set: [[r1, srl1, "100", changed, ""]]}}
  - caption: "config sends srl1 a JSON-RPC set with an update at the neighbor's path. SR Linux commits it as one transaction."
    send: [{path: [ctl, sw1, srl1], label: "set update /…/neighbor[10.0.1.0]", color: "#e8590c"}]
    tables: {"the peering standard": {set: [[srl1, r1, "100", changed, ""]]}}
  - caption: "Run 2: each module compares the data with what the router has, finds them equal, and sends nothing. Both report ok."
    send: [{path: [ctl, sw1, r1], label: "read", color: "#1c7ed6"}, {path: [ctl, sw1, srl1], label: "read", color: "#1c7ed6"}]
    tables: {"the peering standard": {set: [[r1, srl1, "100", changed, ok], [srl1, r1, "100", changed, ok]]}}
```

```show
title: "network.yml's runs, router by router"
text: "Step through the two runs and the preview with a limit of 50, as ansible-playbook prints them."
simplifies: "Output trimmed to each task's result lines and the recaps, with the recap's column padding removed; the play headers are left out."
scene:
  - {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-network, ansible-core 2.19.11 on ctl"}
  - type: lanes
    lanes: [r1, srl1]
    slots: [{run1: run 1}, {run2: run 2}, {check: preview with limit 50}]
simulate:
  - caption: "Run 1. Each router's task runs once per peer, and each finds something to add."
    pins: {now: run1}
    run:
      cmd: ansible-playbook network.yml
      out: |
        TASK [Each peer's description and prefix limit] ********************************
        changed: [r1] => (item=srl1)
        ...
        TASK [Each peer's description and prefix limit] ********************************
        changed: [srl1] => (item=r1)
      hl: {"changed: [r1] => (item=srl1)": warn, "changed: [srl1] => (item=r1)": warn}
    mark: {r1.run1: {text: updated (changed), tone: warn}, srl1.run1: {text: updated (changed), tone: warn}}
  - caption: "The recap counts one task per router, and that task changed."
    run:
      out: |
        PLAY RECAP *********************************************************************
        r1 : ok=1 changed=1 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
        srl1 : ok=1 changed=1 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
      hl: {"changed=1": warn}
  - caption: "Run 2. Both modules find the routers already as the data says, so they send nothing and report ok."
    pins: {now: run2}
    run:
      cmd: ansible-playbook network.yml
      out: |
        ok: [r1] => (item=srl1)
        ...
        ok: [srl1] => (item=r1)
      hl: {"ok: [r1] => (item=srl1)": ok, "ok: [srl1] => (item=r1)": ok}
    mark: {r1.run2: {text: nothing to do (ok), tone: ok}, srl1.run2: {text: nothing to do (ok), tone: ok}}
  - caption: "A preview (--check --diff) with a limit of 50 prefixes. FRR's module, frr_bgp, only says it would change; it prints no diff."
    pins: {now: check}
    run:
      cmd: ansible-playbook network.yml --check --diff
      out: |
        TASK [Each peer's description and prefix limit] ********************************
        changed: [r1] => (item=srl1)
      hl: {"changed: [r1] => (item=srl1)": warn}
    mark: {r1.check: {text: "would change, no diff", tone: warn}}
  - caption: "SR Linux's collection prints the diff in SR Linux's own format: 100 out, 50 in."
    run:
      out: |
        TASK [Each peer's description and prefix limit] ********************************
              network-instance default {
                  protocols {
                      bgp {
                          neighbor 10.0.1.0 {
                              afi-safi ipv4-unicast {
                                  ipv4-unicast {
                                      prefix-limit-accepted {
        -                                 max-received-routes 100
        +                                 max-received-routes 50
      hl: {"-                                 max-received-routes 100": bad, "+                                 max-received-routes 50": ok}
    mark: {srl1.check: {text: "would change, diff", tone: warn}}
```

**Predict.** The data says `max_prefixes: 100`, and each router receives one prefix from the other. Will adding the limit reset either BGP session?

**Task 2.** Write the data and `network.yml`, run it, then run it again:

```bash on:ctl
cd /root/ans
cat > host_vars/r1.yml <<'YAML'
---
# r1's BGP: its AS, and one entry per eBGP peer
bgp_asn: 65001
bgp_peers:
  - {address: 10.0.1.1, asn: 65002, name: srl1, max_prefixes: 100}
YAML
cat > host_vars/srl1.yml <<'YAML'
---
# srl1's BGP: its AS, and one entry per eBGP peer
bgp_asn: 65002
bgp_peers:
  - {address: 10.0.1.0, asn: 65001, name: r1, max_prefixes: 100}
YAML
cat > network.yml <<'YAML'
---
# network.yml: every eBGP session has a description and a limit on the prefixes it accepts
- name: The peering standard on FRR
  hosts: frr
  gather_facts: false
  tasks:
    - name: Each peer's description and prefix limit
      frr.frr.frr_bgp:
        config:
          bgp_as: "{{ bgp_asn }}"
          neighbors:
            - neighbor: "{{ item.address }}"
              remote_as: "{{ item.asn }}"
              description: "{{ item.name }}"
          address_family:
            - afi: ipv4
              neighbors:
                - neighbor: "{{ item.address }}"
                  maximum_prefix: "{{ item.max_prefixes }}"
        operation: merge
      loop: "{{ bgp_peers }}"
      loop_control:
        label: "{{ item.name }}"

- name: The peering standard on SR Linux
  hosts: srl
  gather_facts: false
  tasks:
    - name: Each peer's description and prefix limit
      nokia.srlinux.config:
        update:
          - path: "/network-instance[name=default]/protocols/bgp/neighbor[peer-address={{ item.address }}]"
            value:
              description: "{{ item.name }}"
              afi-safi:
                - afi-safi-name: ipv4-unicast
                  ipv4-unicast:
                    prefix-limit-accepted:
                      max-received-routes: "{{ item.max_prefixes }}"
      loop: "{{ bgp_peers }}"
      loop_control:
        label: "{{ item.name }}"
YAML
ansible-playbook network.yml
ansible-playbook network.yml
```

| Line | What it does |
|---|---|
| `bgp_peers:` | a list of peers, each a dictionary written on one line (`{key: value, …}`) |
| `bgp_as`, `remote_as` | `frr_bgp` needs the AS of `router bgp` and of the neighbor to find the right place |
| `operation: merge` | add or change what is given; leave the rest of `router bgp` alone |
| `loop: "{{ bgp_peers }}"` | one run of the task per peer; `loop_control: label:` prints only the peer's name, not the whole item |
| `update: - path: …` | the neighbor's place in SR Linux's model; `value:` is what to set under it |
| `afi-safi-name: ipv4-unicast` | the address family, as SR Linux names it |

### What happened

The first run:

```text
TASK [Each peer's description and prefix limit] ********************************
changed: [r1] => (item=srl1)
...
TASK [Each peer's description and prefix limit] ********************************
changed: [srl1] => (item=r1)

PLAY RECAP *********************************************************************
r1                         : ok=1    changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
srl1                       : ok=1    changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

and the second: `ok: [r1] => (item=srl1)`, `ok: [srl1] => (item=r1)`, and `changed=0` for both. On each router:

```on:r1
show running-config bgpd
```

```on:srl1
info network-instance default protocols bgp neighbor 10.0.1.0
```

`r1` now has `neighbor 10.0.1.1 description srl1` and, under `address-family ipv4 unicast`, `neighbor 10.0.1.1 maximum-prefix 100`; `srl1` has the description and `prefix-limit-accepted` with `max-received-routes 100`. The Predict: no reset. **Tests** → *BGP on r1* shows the session's uptime still counting from before the change, because a description and a limit that isn't exceeded don't affect a running session.

**What if.** Preview a stricter limit of 50 with `--check --diff`, then put it back:

```bash on:ctl
cd /root/ans
sed -i 's/max_prefixes: 100/max_prefixes: 50/' host_vars/r1.yml host_vars/srl1.yml
ansible-playbook network.yml --check --diff
sed -i 's/max_prefixes: 50/max_prefixes: 100/' host_vars/r1.yml host_vars/srl1.yml
```

```text
TASK [Each peer's description and prefix limit] ********************************
changed: [r1] => (item=srl1)
...
TASK [Each peer's description and prefix limit] ********************************
      network-instance default {
          protocols {
              bgp {
                  neighbor 10.0.1.0 {
                      afi-safi ipv4-unicast {
                          ipv4-unicast {
                              prefix-limit-accepted {
-                                 max-received-routes 100
+                                 max-received-routes 50
```

Both would change. SR Linux's collection shows the diff, in SR Linux's own format; `frr_bgp` only reports that it would change. Check-mode support is each module's own work, and they don't all do the same.

```quiz
question: "Why does the SR Linux task set prefix-limit-accepted rather than prefix-limit-received?"
choices:
  - text: "FRR's maximum-prefix counts prefixes after the inbound policy by default, as prefix-limit-accepted does, so the standard means the same on both"
    correct: true
    why: "prefix-limit-received counts before the import policy, so with a filtering policy it would trip earlier than FRR's limit."
  - text: "prefix-limit-received doesn't exist in SR Linux 25.10"
    why: "Both exist; SR Linux lets you set one of them per address family."
  - text: "prefix-limit-accepted doesn't tear the session down"
    why: "Both tear the session down when exceeded, unless prevent-teardown is set."
```

## Part 3 — Proof from the routers' state

### The idea

`changed` and `ok` say what the modules did, not what the routers now do. As in `ans-play-testing`, the proof is a post-check that reads the **operational state** and asserts it matches the data: each session Established, with the description and the limit the data gives.

The two routers report state differently, so the post-check reads each its own way:

| | FRR | SR Linux |
|---|---|---|
| how | `ansible.netcommon.cli_command`: `show bgp neighbors 10.0.1.1 json` in `vtysh` | `nokia.srlinux.get` of the neighbor's path, from the state datastore |
| session up | `bgpState == "Established"` | `session-state == "established"` |
| description | `nbrDesc` | `description` |
| limit | `addressFamilyInfo.ipv4Unicast.prefixAllowedMax` | `ipv4-unicast.prefix-limit-accepted.max-received-routes` in the `ipv4-unicast` entry of `afi-safi` |

```show
title: "Asserting on state, not on reports"
text: "Step through verify_network.yml on both routers."
simplifies: "Each read is drawn as one request and one reply; the JSON replies have dozens of fields, of which three are checked."
tables:
  "verify_network.yml":
    columns: [router, "session up", description, limit]
    rows: []
simulate:
  - caption: "On r1: cli_command types show bgp neighbors 10.0.1.1 json into vtysh and gets FRR's JSON back."
    send: [{path: [ctl, sw1, r1], label: "show bgp neighbors … json", color: "#1c7ed6"}, {path: [r1, sw1, ctl], label: "bgpState, nbrDesc, …", color: "#2b8a3e", at: 0.9}]
  - caption: "assert compares three fields with r1's data: Established, srl1, 100."
    tables: {"verify_network.yml": {set: [[r1, Established, srl1, "100"]]}}
  - caption: "On srl1: get reads the neighbor's path from the state datastore over JSON-RPC."
    send: [{path: [ctl, sw1, srl1], label: "get state …/neighbor[10.0.1.0]", color: "#1c7ed6"}, {path: [srl1, sw1, ctl], label: "session-state, …", color: "#2b8a3e", at: 0.9}]
  - caption: "The assert picks the ipv4-unicast entry from the afi-safi list by name and checks it with the same data: established, r1, 100."
    tables: {"verify_network.yml": {set: [[srl1, established, r1, "100"]]}}
```

```show
title: "verify_network.yml's answer"
text: "Step through what the post-check prints: one assert line per peer, then the recap."
simplifies: "Output trimmed to the assert tasks and the recap, with the recap's column padding removed; the read tasks print ok the same way."
scene: {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-network, ansible-core 2.19.11 on ctl"}
simulate:
  - caption: "On r1 the assert passes for the peer srl1: Established, description srl1, limit 100. The assert's quiet: true keeps it to one line."
    run:
      cmd: ansible-playbook verify_network.yml
      out: |
        TASK [Each peer is Established, with its description and prefix limit] *********
        ok: [r1] => (item=srl1)
      hl: {"ok: [r1] => (item=srl1)": ok}
  - caption: "On srl1 it passes for the peer r1, read from what SR Linux is running now (its state datastore)."
    run:
      out: |
        TASK [Each peer is established, with its description and prefix limit] *********
        ok: [srl1] => (item=r1)
      hl: {"ok: [srl1] => (item=r1)": ok}
  - caption: "No host failed, and nothing changed: the post-check only reads. A mismatch would have printed fatal with the task's own message (fail_msg), and failed=1."
    run:
      out: |
        PLAY RECAP *********************************************************************
        r1 : ok=2 changed=0 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
        srl1 : ok=2 changed=0 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
      hl: {"failed=0": ok}
```

**Predict.** SR Linux's `afi-safi` list in the state datastore holds an entry for every address family, enabled or not. Why would `afi-safi[0]` be the wrong way to find `ipv4-unicast`?

**Task 3.** Write `verify_network.yml` and run it:

```bash on:ctl
cd /root/ans
cat > verify_network.yml <<'YAML'
---
# verify_network.yml: every peer in the data is up, with the description and limit the data gives
- name: Verify BGP on FRR
  hosts: frr
  gather_facts: false
  tasks:
    - name: Read each peer's state as JSON
      ansible.netcommon.cli_command:
        command: "show bgp neighbors {{ item.address }} json"
      register: nbr
      loop: "{{ bgp_peers }}"
      loop_control:
        label: "{{ item.name }}"

    - name: Each peer is Established, with its description and prefix limit
      ansible.builtin.assert:
        that:
          - peer.bgpState == "Established"
          - peer.nbrDesc == item.name
          - peer.addressFamilyInfo.ipv4Unicast.prefixAllowedMax == item.max_prefixes
        fail_msg: "{{ inventory_hostname }}: the session to {{ item.name }} doesn't match the data"
        quiet: true
      vars:
        peer: "{{ (nbr.results[i].stdout | from_json)[item.address] }}"
      loop: "{{ bgp_peers }}"
      loop_control:
        index_var: i
        label: "{{ item.name }}"

- name: Verify BGP on SR Linux
  hosts: srl
  gather_facts: false
  tasks:
    - name: Read each peer from the state datastore
      nokia.srlinux.get:
        paths:
          - path: "/network-instance[name=default]/protocols/bgp/neighbor[peer-address={{ item.address }}]"
            datastore: state
      register: nbr
      loop: "{{ bgp_peers }}"
      loop_control:
        label: "{{ item.name }}"

    - name: Each peer is established, with its description and prefix limit
      ansible.builtin.assert:
        that:
          - peer['session-state'] == "established"
          - peer.description == item.name
          - v4['ipv4-unicast']['prefix-limit-accepted']['max-received-routes'] == item.max_prefixes
        fail_msg: "{{ inventory_hostname }}: the session to {{ item.name }} doesn't match the data"
        quiet: true
      vars:
        peer: "{{ nbr.results[i].result[0] }}"
        v4: "{{ peer['afi-safi'] | selectattr('afi-safi-name', 'search', 'ipv4-unicast$') | first }}"
      loop: "{{ bgp_peers }}"
      loop_control:
        index_var: i
        label: "{{ item.name }}"
YAML
ansible-playbook verify_network.yml
```

| Line | What it does |
|---|---|
| `register: nbr` with `loop:` | a looped task registers a list, `nbr.results`, one entry per peer, in the loop's order |
| `index_var: i` | the loop's position, so the assert for peer `i` reads the state read for peer `i` |
| `stdout \| from_json` | FRR printed JSON as text; `from_json` turns it into a dictionary |
| `vars: peer: …` | a variable for this task only, so the conditions stay short |
| `peer['session-state']` | brackets, because a name with a dash can't be written as `peer.session-state` |
| `selectattr('afi-safi-name', 'search', 'ipv4-unicast$') \| first` | keeps the `afi-safi` entries whose name ends in `ipv4-unicast` and takes the first |

### What happened

```text
TASK [Each peer is Established, with its description and prefix limit] *********
ok: [r1] => (item=srl1)
...
TASK [Each peer is established, with its description and prefix limit] *********
ok: [srl1] => (item=r1)

PLAY RECAP *********************************************************************
r1                         : ok=2    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
srl1                       : ok=2    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

Both routers' state matches the data. The Predict: in the state datastore, SR Linux lists `afi-safi` entries for Ethernet VPN (EVPN), IPv4, IPv6 and route targets, and EVPN comes first; and the state names them with a module prefix, `srl_nokia-common:ipv4-unicast`. So the check finds the entry by name, with `search` and `$` for "ends with", instead of by position.

### Two ways to change a router

| | Resource modules (this lab) | Template and reload (`auto-iac-templates`) |
|---|---|---|
| what the data describes | one part of the configuration: a neighbor's description and limit | the whole configuration |
| what happens to the rest | left as it is | removed, if the template doesn't produce it |
| a hand-made change elsewhere | stays, unnoticed | reported as drift and undone |
| one vendor or many | one module per vendor; the data can be shared | one template per vendor |
| check mode | as good as each module makes it | the reload tool's own diff |

Neither is better everywhere. A team that owns a router's whole configuration gains from the template's "the file is the truth". A team that owns one part of a shared router, such as the peering standard here, gains from changing only that part.

```quiz
question: "Someone adds a static route to r1 by hand. What does the next run of network.yml do about it?"
choices:
  - text: "Nothing: frr_bgp with merge manages only the BGP settings it is given, so the route stays and nobody is told"
    correct: true
    why: "A resource module's scope is its resource; anything outside it is not compared. A template-and-reload approach would have reported and removed it."
  - text: "It removes the route, because it isn't in the data"
    why: "Only an approach that owns the whole configuration removes what it doesn't produce; merge never removes anything."
  - text: "It reports changed for r1"
    why: "It compares only BGP neighbors and address families; the route is outside what it reads."
```

## Implementation notes

- **`frr.frr` is deprecated.** Its maintainers marked it end of life in December 2025, and its documentation says it isn't supported with ansible-core later than 2.17. With ansible-core 2.19.11 every module this lab uses worked; `frr_facts` accepts `gather_subset` values `default`, `config`, `hardware` and `interfaces`. Keep it pinned, and plan for the template method from `auto-iac` or a maintained successor when it breaks.
- **`network_cli` and Paramiko.** `network_cli` prefers `ansible-pylibssh` and falls back to Paramiko when it is missing, with a warning. Paramiko then prints deprecation warnings of its own. Neither changes the result.
- **SR Linux's JSON-RPC server** isn't enabled in the factory configuration. `srl1`'s startup configuration turns it on for HTTP in the `default` network instance, where its management port is in this lab.
- **Prefix-limit types.** SR Linux refuses a configuration with both `prefix-limit-accepted` and `prefix-limit-received` in one address family: `Different types of prefix-limit are not supported at the same time`.
- **Address-family names.** In the state datastore, SR Linux returns `afi-safi-name` with its module prefix (`srl_nokia-common:ipv4-unicast`); in configuration you write `ipv4-unicast`.

## Summary

- A network module runs on the control node, not on the router. The connection plugin decides how it reaches the router: by typing commands over SSH, or by sending requests to the router's web API.
- You reached FRR over SSH and SR Linux over JSON-RPC, and proved both connections with a read-only play before changing anything.
- You wrote one peering standard as data, one entry per peer, and applied it to both routers through each vendor's collection. The second run reported no changes.
- Both modules change only the part of the configuration they are given and leave the rest alone. A template that renders the whole configuration also removes whatever it doesn't produce.
- The two systems count prefixes differently, so the settings must be chosen to match: FRR's limit and SR Linux's accepted-prefix limit both count what passed the inbound policy.
- Exceeding a prefix limit tears the session down by default. Adding a description and a limit that isn't exceeded left the running sessions up.
- You proved the result from each router's operational state: the session is established, and the description and the limit match the data. A list entry is found by its name, not by its position.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Connection plugin | the part of Ansible that decides how a module talks to a device, set per group | Network modules run on the control node |
| JSON-RPC | a small protocol of requests, each naming a method, its parameters and an id that the reply repeats | Network modules run on the control node |
| Network resource module | a module that manages one section of a device's configuration on its own | Two collections, two styles |
| Merge | adding what the task describes and leaving the rest of the configuration alone | Two collections, two styles |
| Path | the place of a setting in SR Linux's data model | Two collections, two styles |
| YANG | the language SR Linux's data model is written in, for both configuration and state | Two collections, two styles |
| Prefix limit | the most prefixes a router accepts from a peer before it closes the session | Prefix limits on the two systems |
| Cease notification | the BGP message that closes a session and can say why | Prefix limits on the two systems |
| State datastore | what the router is doing now, not only what was configured | Part 1 — Reaching each router |
| Operational state | what the routers now do, read by the post-check and compared with the data | Part 3 — Proof from the routers' state |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ans-play-network
```

## Security lens

- **Plain HTTP.** `srl1`'s JSON-RPC runs over HTTP here, so `admin`'s password crosses the management network readable. In production, use HTTPS with the router's certificate checked (`ansible_httpapi_use_ssl: true` and `ansible_httpapi_validate_certs: true`).
- **Accounts.** `admin` on SR Linux can do everything. Give automation its own account with a role that allows only what its playbooks change, so a mistake or a stolen password reaches only that.
- **The `ansible` account on r1** logs in straight into `vtysh`, so it can't get a Linux shell on the router. That limits what a leaked password allows; restricting it to `ctl`'s address in `sshd` limits who can use it.
- **Prefix limits are a defense.** The standard itself is a security measure: a peer that leaks a full routing table, or is used to do so, loses its session instead of filling the router's memory.

## Further consideration

1. The standard says 100 prefixes for every peer. What would you put in the data instead for a peer that legitimately sends 600, and who should approve it?
2. `network.yml` changes routers of two vendors from the same data. What would you need to add a third vendor, and which part would stay unchanged?
3. Both sessions drop the moment a peer exceeds its limit. When would you set `prevent-teardown` on SR Linux, or a warning-only limit, and what would you lose?

## Reference

- [Ansible docs, How network automation is different](https://docs.ansible.com/projects/ansible/latest/network/getting_started/network_differences.html#execution-on-the-control-node): modules on the control node, `network_cli` and `httpapi` (Introduction; Concepts)
- [Collection index](https://docs.ansible.com/ansible/latest/collections/index.html), Ansible documentation: collection namespaces of network vendors, among them `cisco`, `arista` and `junipernetworks` (Introduction)
- [Ansible docs, FRR platform options](https://docs.ansible.com/projects/ansible/latest/network/user_guide/platform_frr.html#example-cli-group-vars-frr-yml): `network_cli` group variables for FRR (Part 1)
- [`frr.frr` collection](https://docs.ansible.com/projects/ansible/latest/collections/frr/frr/index.html): `frr_facts`, `frr_bgp`, and the deprecation notice (Parts 1–2, Implementation notes)
- [frr.frr on GitHub](https://github.com/ansible-collections/frr.frr): the collection's source and support statement (Implementation notes)
- [SR Linux Ansible collection](https://learn.srlinux.dev/ansible/collection/): `get`, `config`, `cli`, `validate` (Parts 1–3)
- [SR Linux collection, config check mode](https://learn.srlinux.dev/ansible/collection/config/#check-mode): check mode and diff for `config` (Part 2)
- [FRR docs, BGP: maximum-prefix](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-maximum-prefix-NUMBER-force): what FRR counts and what happens when the limit is exceeded (Concepts, Part 2)
- [SR Linux 25.10, BGP prefix limits](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html#prefix_limit_for_bgp_neighbors): `prefix-limit-accepted`, `prefix-limit-received`, `prevent-teardown`, defaults (Concepts, Part 2)
- [FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html): `show bgp neighbors … json` (Part 3)
- [JSON-RPC 2.0 Specification](https://www.jsonrpc.org/specification), JSON-RPC Working Group, origin date 2010-03-26: "stateless, light-weight", "transport agnostic", the request's method, params and id (Concepts; Going deeper)
- [Ansible docs, Network resource modules](https://docs.ansible.com/ansible/latest/network/user_guide/network_resource_modules.html): configuration in sections, "simplify and standardize", the merged and overridden states and the warning (Concepts)
- M. Bjorklund (ed.), [RFC 6020, YANG - A Data Modeling Language for the Network Configuration Protocol (NETCONF)](https://www.rfc-editor.org/rfc/rfc6020.html), October 2010: Abstract, configuration and state data (Concepts; Going deeper)
- J. Durand, I. Pepelnjak and G. Doering, [RFC 7454, BGP Operations and Security](https://www.rfc-editor.org/rfc/rfc7454.html#section-8), February 2015, BCP 194: §8, limits for peers and upstreams, the full table, routers' memory, two thresholds (Concepts; Going deeper)
- E. Chen and V. Gillet, [RFC 4486, Subcodes for BGP Cease Notification Message](https://www.rfc-editor.org/rfc/rfc4486.html), April 2006: §1 motivation, §3 and §4 subcode 1, "Maximum Number of Prefixes Reached", and its data (Concepts; Going deeper)
