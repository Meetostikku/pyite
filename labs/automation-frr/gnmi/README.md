# Model-driven get and set over SSH (no gNMI)

## Introduction

**What gNMI is.** A router's Yet Another Next Generation (YANG) tree is only useful to a program if
the program can reach it over the network. The gRPC Network Management Interface (gNMI) is a
protocol for exactly that. It is published by OpenConfig, an open source project led by an Operator
Working Group of network operators ([OpenConfig](https://www.openconfig.net/)), and it was built for
configuration and telemetry
([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md),
introduction). A program asks a router what it supports, reads paths with `Get`, and changes them
with `Set`, instead of typing commands and parsing the replies.

**Where it came from.** `auto-reading-gnmi-telemetry` tells how network operators pushed for gNMI
and how it reached the Internet Engineering Task Force (IETF) as a draft. The specification names
its contributors: Paul Borman, Marcus Hines, Carl Lebsack, Chris Morrow, Anees Shaikh, Rob Shakir,
Wen Bo Li and Darren Loher. Its version 0.10.0 is dated May 25, 2023
([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md)).

**Where this lab fits.** It is the module's second lab, after `auto-yang` and the reading
`auto-reading-gnmi-telemetry`, and it is about `Get` and `Set`; `auto-telemetry` covers the fourth
operation, `Subscribe`. The SR Linux version uses gNMI itself. The FRR version, `auto-gnmi-frr`,
learns the same operations over Secure Shell (SSH), because FRR has no gNMI server.

## Before you start

- `auto-yang-frr`: Yet Another Next Generation (YANG) trees, paths, `running` versus operational datastores, and atomic transactions in FRRouting (FRR).
- `auto-reading-gnmi-telemetry`: deeper dive into the gRPC Network Management Interface (gNMI) protocol stack, `JSON_IETF` encoding rules, `SetRequest` execution order, and idempotence.
- `auto-primer`: overview of gNMI operations (`Capabilities`, `Get`, `Set`, `Subscribe`).

## Scenario

An automation host, `ctrl`, sits on the management Local Area Network (LAN) (`192.168.1.0/24`) with FRR router `r1`. `r1` peers with `r2` over `10.0.1.0/31`.

**What this lab does not run.** The Nokia SR Linux version of this lab uses gNMI: gRPC, the `gnmic` client, and Transport Layer Security (TLS) on port `57400`. FRR 10.4 has no gNMI server, and no open-source gNMI server for FRR exists, so none of that runs here.

What FRR *does* have is the thing gNMI is a doorway into. Its management daemon, `mgmtd`, holds a YANG-modeled configuration with candidate and running datastores. It takes edits with `merge` and `replace` semantics, and it commits them as transactions. In this lab `ctrl` reaches `mgmtd` over Secure Shell (SSH) instead of gRPC. You learn the gNMI ideas on that real machinery: discover, get by type, update versus replace, atomic multi-path set, and idempotence. A mapping table shows exactly how each step would look in gNMI.

Right now, `r1`'s SSH server listens only on its out-of-band management port, not on the LAN where `ctrl` sits, and `ctrl`'s key is not yet trusted. Also, `r1`'s loopback `lo0` carries a stale Internet Protocol (IP) version 4 (IPv4) address, `10.255.99.1/32`, next to its intended address `10.255.10.1/32`. A previous manual change left it behind.

In this lab you open `r1`'s management Application Programming Interface (API) to `ctrl` and discover its YANG modules. You read configuration and state as YANG JavaScript Object Notation (JSON). You use `replace` to wipe out the stale address that `merge` leaves behind. Finally, you create a new loopback plus a static route atomically and idempotently with a single set.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `ctrl` | automation host (`frr-api` over SSH) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | managed router (FRR) | `lo` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (stale); `lo1` `10.255.20.1/32` (Task 3) | `eth1` `192.168.1.1/24` → `ctrl`; `eth2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (FRR) | `lo` `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `r1` |

## Concepts for this lab

### What gNMI is, and what stands in for it here

In `auto-yang-frr` you walked FRR's YANG tree by hand in the Command-Line Interface (CLI). Programs need the same tree over the network. gNMI gives them a dedicated API built on **gRPC**, a Remote Procedure Call (RPC) framework. From the top down, gRPC carries binary Protocol Buffers messages over Hypertext Transfer Protocol (HTTP) version 2. HTTP/2 is encrypted with TLS and runs over Transmission Control Protocol (TCP), commonly on port `57400`. For the full protocol walkthrough, see `auto-reading-gnmi-telemetry`.

```mermaid
block-beta
  columns 2
  A["gNMI RPCs (Capabilities · Get · Set · Subscribe)"] A2["frr-api: capabilities · get · set"]
  B["gRPC + Protocol Buffers framing"] B2["vtysh commands (show mgmt, mgmt edit, mgmt commit)"]
  C["HTTP/2 (multiplexed streams)"] C2["SSH channel (one per request)"]
  D["TLS (encryption + certificates)"] D2["SSH encryption + host and user keys"]
  E["TCP port 57400 / IP"] E2["TCP port 22 / IP"]
```

The left column is gNMI's stack; the right column is what this lab uses. The bottom three layers do the same jobs: a reliable connection, encryption, and proof of identity. SSH checks identity with keys, just as TLS checks certificates:

- `ctrl` verifies `r1`'s **host key**. The first time `ctrl` connects, it records the key in `~/.ssh/known_hosts`; from then on it refuses a different one.
- `r1` verifies `ctrl`'s **user key**.

The difference is above that: gNMI's RPCs are a typed, vendor-neutral contract, while `vtysh` commands are FRR's own. `ctrl` carries a 45-line Bash client, `frr-api`, that turns three gNMI-style operations into those commands. You will read all of it in Part 1.

The other real difference is efficiency. HTTP/2 multiplexes many requests and streams over one long-lived connection, so a gNMI controller pays one handshake. `frr-api` opens a fresh SSH connection per request. For three routers that doesn't matter; for three thousand it does, which is one reason gNMI exists.

The two transports were built for different users. SSH began as a secure replacement for remote login tools. Tatu Ylönen first published SSH on the Internet in July 1995, and his 1996 paper describes
it as a replacement for rsh, rlogin, rcp, rdist and telnet
([Ylönen, "SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.ps)).
The Internet Engineering Task Force (IETF) standardized the protocol later; its architecture
document, Request for Comments (RFC) 4251, is dated January 2006 ([RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html)).

gNMI is much newer. It is published by OpenConfig, an open source project led by an Operator Working Group of network operators ([OpenConfig](https://www.openconfig.net/)), and it was built for configuration and telemetry ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md), introduction). SSH, by contrast, is a general secure channel: any command can run inside it, including one that prints JSON, and that is how this lab uses it.

### Capabilities, Get, and JSON_IETF encoding

gNMI defines four RPCs (OpenConfig gNMI specification §3):

- **`Capabilities`** (§3.2): asks the target which gNMI version, YANG modules (with organization and revision), and value encodings it supports.
- **`Get`** (§3.3): fetches one or more paths from a chosen view: `CONFIG` (running configuration only), `STATE` (read-only operational state), or `ALL` (both merged).
- **`Set`** (§3.4): modifies configuration in a single atomic transaction.
- **`Subscribe`** (§3.5): streams telemetry updates (covered in `auto-telemetry-frr`).

Values in `Get` and `Set` travel in a chosen **encoding**. **`JSON_IETF`** follows Request for Comments (RFC) 7951 (*JSON Encoding of Data Modeled with YANG*). It is JSON whose keys match YANG names, with the rules `auto-yang-frr` showed:

- keys carry a `module-name:` prefix when they cross namespaces;
- YANG lists become JSON arrays;
- 64-bit integer counters become JSON strings (RFC 7951 §6.1), so JavaScript parsers never lose precision.

FRR's `mgmtd` speaks exactly this encoding (and Extensible Markup Language (XML)). So every JSON block in this lab is what a `JSON_IETF` reply would carry.

On the wire, gNMI does not send a path as one text string. A `Path` is a structured message (gNMI specification §2.2.2). It is a list of `PathElem` entries, each a node `name` plus an optional `key` map. So `/interface[name=lo0]/...` travels as an element `interface` with key `name=lo0`, and so on. FRR's `mgmtd` takes the same path as an XPath string: `/frr-interface:lib/interface[name="lo0"]`.

A `GetResponse` carries `Notification` messages. Each one is stamped with a 64-bit nanosecond `timestamp` from the router's own clock, and carries an `Update` with the matched path and its typed value. `mgmtd`'s replies carry the data but no timestamp; in Part 1 you will see what that costs.

### Atomic Set: delete, replace, update, and idempotence

A single gNMI `SetRequest` can bundle any combination of three operations (gNMI spec §3.4 and §3.4.1):

1. **`delete`**: removes the listed paths.
2. **`replace`**: overwrites the entire subtree at each path. Anything under that path that is missing from your payload is deleted.
3. **`update`**: merges your leaves into the existing tree, leaving sibling entries untouched.

The target executes `delete`, then `replace`, then `update`, and commits all of them as one **atomic transaction**. If any operation violates the YANG schema, the target rejects the entire `SetRequest`.

FRR's `mgmt edit` has the same verbs, under the names that the Network Configuration Protocol (NETCONF), RFC 6241, gave them:

- `merge` is gNMI's `update`;
- `replace` is `replace`;
- `delete` and `remove` both delete. `delete` fails if the data isn't there; `remove` doesn't.

`frr-api set` stages every edit you give it, in the order you give it, then commits once.

```mermaid
flowchart LR
  REQ["frr-api set<br/>(one request)"] --> E1["stage edit 1"]
  E1 --> E2["stage edit 2 …"]
  E2 --> V{"every edit<br/>accepted?"}
  V -->|no| RB["mgmt commit abort<br/>nothing committed"]
  V -->|yes| OK["mgmt commit apply<br/>one transaction"]
```

**Idempotence** means that applying the same request once or ten times leaves the router in exactly the same state. `replace` declares the complete desired subtree, and `merge` on keyed list entries creates or overwrites entries by their key. So a controller can safely retry a timed-out request without creating duplicates or flapping interfaces. `mgmtd` makes this visible: a commit that changes nothing is not recorded in `show mgmt commit-history`.

A small example shows the difference between `merge` and `replace`. Picture a container whose list holds two entries, A and B, and a payload that lists only A. A `merge` of the container adds A (already there), so B stays. A `replace` of the same container makes it match the payload exactly, so B is deleted. Part 2 runs both on `r1`'s `lo0`, whose addresses sit in the `ipv4-addrs` list inside its `frr-zebra:zebra` container.

### The mapping, step by step

| What you want | gNMI (SR Linux version) | This lab (`frr-api`) | What `r1` runs |
|---|---|---|---|
| Discover models | `Capabilities` | `frr-api capabilities` | `show yang module zebra`, `show yang module staticd` |
| Read config | `Get` `type: CONFIG` | `frr-api get config XPATH` | `show mgmt datastore-contents running xpath XPATH json` |
| Read state | `Get` `type: STATE` | `frr-api get state XPATH` | `show mgmt get-data XPATH` |
| Read both | `Get` `type: ALL` | `frr-api get all XPATH` | `show mgmt get-data XPATH with-config` |
| Merge | `Set` `update` | `frr-api set merge XPATH JSON` | `mgmt edit merge XPATH JSON` |
| Replace | `Set` `replace` | `frr-api set replace XPATH JSON` | `mgmt edit replace XPATH JSON` |
| Delete | `Set` `delete` | `frr-api set delete XPATH` | `mgmt edit delete XPATH` |
| Commit atomically | implicit in one `Set` | implicit in one `frr-api set` | `mgmt commit apply` (or `abort`) |

## Part 1 — Discover and get over SSH

### Discovering what a router speaks before touching it

A controller managing mixed hardware cannot guess which YANG modules or encodings a router supports, so it asks first. Once it knows the target has `frr-interface` and `frr-zebra`, it can read any path straight into structured JSON. There is no screen-scraping and no regular expression, and you choose explicitly between configuration and state.

Try it before Task 1, from `ctrl`:

```bash on:ctrl
ssh r1 "vtysh -c 'show version'"
```

```text
ssh: connect to host 192.168.1.1 port 22: Connection refused
```

`ctrl`'s `~/.ssh/config` sets three things. `r1` means user `netops` at `192.168.1.1`. A new host key is trusted on first sight (`StrictHostKeyChecking accept-new`). SSH's own chatter is kept quiet (`LogLevel ERROR`), so only `r1`'s answer comes back. Nothing on `r1` is listening there. On `r1`, look at why:

```bash on:r1
cat /etc/ssh/sshd_config
ss -tlnp | grep :22
```

```text
# r1's SSH server. It listens only where a ListenAddress line says.
ListenAddress 172.20.20.9
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin no
LISTEN 0      128      172.20.20.9:22         0.0.0.0:*    users:(("sshd",pid=135,fd=3))
```

`sshd` listens only on `eth0`, the out-of-band management network (your address may differ). That is the same situation the SR Linux version starts from: the API server is up, just not where `ctrl` can reach it. Passwords are off (`PasswordAuthentication no`): only keys get in.

```show
title: Discover and get over SSH (TCP 22)
text: "Live: SSH traffic on ctrl–r1 (TCP 22) once Task 1 opens r1's API to the LAN."
live:
  link: ctrl:eth1
  filter: tcp port 22
  label: "SSH (encrypted)"
  color: "#1c7ed6"
simulate:
  - caption: "ctrl opens an SSH session to r1 on TCP port 22; each side proves its identity with a key."
    send:
      - {from: ctrl, to: r1, label: "SSH key exchange", color: "#1c7ed6"}
    ports: {r1:eth1: {text: "sshd :22", tone: info}}
  - caption: "ctrl asks for the YANG modules; r1's vtysh answers with module names and revisions."
    send:
      - {from: ctrl, to: r1, label: "show yang module", color: "#1c7ed6"}
      - {from: r1, to: ctrl, label: "models + revisions", color: "#2b8a3e", at: 0.7}
  - caption: "ctrl reads /frr-interface:lib/interface[name=eth2] state; r1 returns YANG JSON."
    send:
      - {from: ctrl, to: r1, label: "get state eth2", color: "#e8590c"}
      - {from: r1, to: ctrl, label: "JSON (RFC 7951)", color: "#c2255c", at: 0.7}
    ports: {r1:eth1: {text: "API active", tone: ok}}
```

**Predict:** `frr-api get config` reads the running datastore. What will it return for `eth2`'s `state/mtu`, a `config false` leaf, and what will `get state` return for the same path?

**Task 1.** On `r1`, open the management API to `ctrl`: authorize `ctrl`'s public key for the `netops` account, and make `sshd` also listen on `192.168.1.1`.

`ctrl`'s public key is in `/root/.ssh/id_ed25519.pub` on `ctrl`. On `r1`:

```bash on:r1
mkdir -p /home/netops/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKSdruR2VEcFdxBmOeNoTFh7Kokr+fM7Crcp1TYRdcdn netops@ctrl' > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh
chmod 700 /home/netops/.ssh
chmod 600 /home/netops/.ssh/authorized_keys
sed -i '1a ListenAddress 192.168.1.1' /etc/ssh/sshd_config
kill -HUP "$(cat /run/sshd.pid)"
```

```vendors
sros:
  cmd: |
    # SR OS: NETCONF (over SSH) is its model-driven API
    configure private
    configure system { management-interface netconf admin-state enable }
    configure system { security user-params local-user user "netops" access netconf true }
    commit
  doc: https://documentation.nokia.com/sr/23-10-1/books/peering-quick-reference/additional-system-configuration.html
junos:
  cmd: |
    # NETCONF over SSH, on port 830 by default
    set system services netconf ssh
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/mc-lag/topics/topic-map/mc-lag-feature-additional-concepts.html
ios-xe:
  cmd: |
    configure terminal
    netconf-yang
    end
    show netconf-yang sessions
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/prog/configuration/1718/b-1718-programmability-cg/m_1718_prog_yang_netconf.html
```

`kill -HUP` tells `sshd` to reread its configuration. The `netops` account belongs to the `frrvty` group, which is what lets it run `vtysh`. Now, from `ctrl`, run one command on `r1`'s API by hand:

```bash on:ctrl
ssh r1 "vtysh -c 'show version'"
```

```text
FRRouting 10.4.1_git (r1) on Linux(6.8.0-151-generic).
Copyright 1996-2005 Kunihiro Ishiguro, et al.
configured with:
    '--prefix=/usr' '--sysconfdir=/etc' '--localstatedir=/var' ...
```

That is the whole transport: SSH carries a `vtysh -c` command and brings back its output. Now read the client that wraps it, then discover `r1`'s models, or run **r1's YANG modules (capabilities)** from **Tests**:

```bash on:ctrl
cat /usr/local/bin/frr-api
frr-api capabilities
```

```text
 Flags: I - Implemented, D - Deviated

 Module                   Version  Revision    Flags  Namespace
 ----------------------------------------------------------------------------------------------------------
 ietf-yang-metadata       1.0      2016-08-05         urn:ietf:params:xml:ns:yang:ietf-yang-metadata
 yang                     1.1      2022-06-16  I      urn:ietf:params:xml:ns:yang:1
 ...
 frr-interface            1.1      2020-02-05  I      http://frrouting.org/yang/interface
 frr-vrf                  1.1      2019-12-06  I      http://frrouting.org/yang/vrf
 ietf-interfaces          1.1      2018-02-20         urn:ietf:params:xml:ns:yang:ietf-interfaces
 frr-route-map            1.1      2019-07-01  I      http://frrouting.org/yang/route-map
 frr-zebra                1.1      2019-06-01  I      http://frrouting.org/yang/zebra
 ...
 frr-routing              1.1      2019-08-15  I      http://frrouting.org/yang/routing
 ...
 Flags: I - Implemented, D - Deviated
 ...
 frr-routing              1.1      2019-08-15  I      http://frrouting.org/yang/routing
 frr-staticd              1.1      2019-12-03  I      http://frrouting.org/yang/staticd
 ...
 frr-bfdd                 1.1      2025-03-03  I      http://frrouting.org/yang/bfdd
```

The first table is `zebra`'s modules, the second `staticd`'s. `I` marks the modules each daemon implements; rows without it are imported only for their type definitions. A gNMI `CapabilityResponse` would carry the same facts: name, organization (here the namespace), and revision. There is no separate encodings list: `mgmtd` speaks JSON and XML.

In `frr-api` itself, notice three things:

- `remote` builds one `ssh r1 "vtysh -c '...' -c '...'"` line.
- `get` picks one of three `vtysh` commands by type.
- `set` stages every edit in a locked session first. It commits, in a second step, only if `vtysh` printed nothing. You will see why in Part 3.

Now read `eth2` three ways, or run **r1 eth2 operational state** from **Tests**:

```bash on:ctrl
frr-api get state '/frr-interface:lib/interface[name="eth2"]'
frr-api get config '/frr-interface:lib/interface[name="eth2"]'
frr-api get all '/frr-interface:lib/interface[name="eth2"]'
```

```vendors
junos:
  cmd: show interfaces ge-0/0/1 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
{
  "frr-interface:lib": {
    "interface": [
      {
        "name": "eth2",
        "vrf": "default",
        "state": {
          "if-index": 23566,
          "mtu": 1500,
          "mtu6": 1500,
          "speed": 10000,
          "metric": 0,
          "phy-address": "aa:c1:ab:b1:f1:c1"
        },
        "frr-zebra:zebra": {
          "state": {
            "up-count": 3,
            "down-count": 3,
            "zif-type": "zif-veth"
          }
        }
      }
    ]
  }
}
```

```text
{
  "frr-interface:interface": [
    {
      "name": "eth2",
      "description": "to-r2",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.0.1.0",
            "prefix-length": 31
          }
        ]
      }
    }
  ]
}
```

The first reply (`state`) holds only `config false` leaves. The second (`config`) holds only what you configured. `get all` merges both into one tree, with `description` and `ipv4-addrs` sitting next to `state`. That is what gNMI's `ALL` returns.

| Field | Meaning |
|---|---|
| top-level key | the module that owns the root of the reply (`frr-interface:lib`, or `frr-interface:interface` when you asked for a list entry) |
| `name` | the list key, the same `eth2` that was in your XPath |
| `state.*` | live values from the kernel, through `zebra` |
| `frr-zebra:zebra` | the augment `zebra` adds to every interface; its own `state` holds up/down counters |

### What happened

`frr-api capabilities` listed the modules each `mgmtd` back-end daemon implements, with their revisions. `get state` and `get config` read two different datastores: operational (served live by `zebra`) and running (held by `mgmtd`). The XPath `/frr-interface:lib/interface[name="eth2"]` is the same path you used in `auto-yang-frr`.

Now the predict question. Ask for a `config false` leaf from the configuration view:

```bash on:ctrl
frr-api get config '/frr-interface:lib/interface[name="eth2"]/state/mtu'
```

```text
(null)
```

`mgmtd` answers `(null)`: there is nothing at that path in running. A gNMI server is stricter: SR Linux returns `InvalidArgument` for the same mistake. Both tell you the same thing, that state is not configuration, so check for both forms in your code. `get state` on the same path returns `"mtu": 1500`.

What none of these replies carry is a **timestamp**. A gNMI `Notification` says when `r1` read the value, by `r1`'s clock. With `frr-api` you only know when the reply arrived at `ctrl`. For counters (Part 2 of `auto-telemetry-frr`), that is the difference between a rate and a guess.

<details class="deeper"><summary>Going deeper: what SSH does on TCP 22, and how it compares with gNMI's TLS</summary>

**Capture** on `ctrl–r1` shows every `frr-api` call as one short SSH session. Its stages, from the
SSH protocol architecture (RFC 4251) and transport (RFC 4253):

1. **Version exchange.** Each side sends a plain-text line such as `SSH-2.0-OpenSSH_<version>`.
   The algorithm lists of the key exchange that follows are readable too; everything after the
   key exchange is encrypted.
2. **Key exchange.** The two sides agree on algorithms and derive session keys (OpenSSH 10.0 and
   later use `mlkem768x25519-sha256`, a hybrid of a post-quantum algorithm and Curve25519, by
   default). `r1` proves its identity by signing with its **host key**; `ctrl`
   compares it with `~/.ssh/known_hosts`. A changed key stops the connection with a warning.
3. **User authentication** (RFC 4252). `ctrl` proves it holds the private key matching the line
   you put in `authorized_keys` by signing a value bound to this session. The private key never
   leaves `ctrl`, and passwords are off on `r1`.
4. **Channel.** `ctrl` opens a session channel and asks it to execute one command, the `vtysh -c
   …` line. Output comes back on the channel, then an exit status, then the connection closes.

TLS in gNMI does steps 2 and 3 with X.509 certificates instead of host keys and `authorized_keys`,
and then keeps the connection open for every later RPC. `frr-api` repeats all four steps per call,
which costs a few round trips and some central processing unit (CPU) time on each call; OpenSSH can keep one master connection open
and reuse it (`ControlMaster`), which is how real SSH-based tools such as Ansible soften this.

NETCONF uses SSH too, but differently: it asks for the `netconf` **subsystem** on port 830 (RFC
6242) instead of running a shell command. With NETCONF 1.1 each XML message is framed in chunks
that start with a length header (RFC 6242 §4.2), so a client never has to guess where an answer
ends; NETCONF 1.0 ended each message with the marker `]]>]]>` instead.

</details>

> **Think about it:** SSH and TLS both encrypt. With `StrictHostKeyChecking accept-new`, `ctrl` trusted `r1`'s host key the first time it saw it. What attack is still possible on that very first connection, and how does gNMI with properly verified TLS certificates (not `--skip-verify`) close it?

```quiz
question: "frr-api get config asks for eth2's state/mtu. What comes back?"
choices:
  - text: "(null), because there is nothing at that path in running"
    correct: true
    why: "mtu under state is config false; get state returns 1500."
  - text: "1500"
    why: "That's what get state returns."
  - text: "InvalidArgument"
    why: "That's how SR Linux's gNMI server answers; mgmtd returns (null). Code should handle both."
```

```quiz
question: "What does a gNMI Notification carry that an frr-api reply doesn't?"
choices:
  - text: "A timestamp of when the router read the value, by its own clock"
    correct: true
    why: "Without it you only know arrival time, which turns rates into guesses."
  - text: "The YANG path"
    why: "Both identify the path."
  - text: "Encryption"
    why: "frr-api runs over SSH, which is encrypted too."
```

## Part 2 — Merge versus replace

### Why merging leaves stale configuration behind

Suppose `r1`'s loopback `lo0` is supposed to have only `10.255.10.1/32`, but an engineer added `10.255.99.1/32` during a test and forgot to remove it. Check `lo0` from `ctrl` right now, or run **r1 lo0 configured addresses** from **Tests**:

```bash on:ctrl
frr-api get config '/frr-interface:lib/interface[name="lo0"]'
```

```text
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "lo0-intent",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.255.10.1",
            "prefix-length": 32
          },
          {
            "ip": "10.255.99.1",
            "prefix-length": 32
          }
        ]
      }
    }
  ]
}
```

Both addresses are in the `ipv4-addrs` list. Suppose your automation sends a `merge` containing `10.255.10.1`. The merge adds it to the list (where it already is), and `10.255.99.1` stays alive forever. A `replace` on the `frr-zebra:zebra` container declares the complete desired subtree.

```show
title: Merge keeps stale state; replace enforces exact intent
text: "Simulated. lo0 starts with two IPv4 addresses. Merge keeps the stale one; replace removes it."
tables:
  "r1: lo0 ipv4-addrs":
    columns: [prefix, status]
    rows:
      - [10.255.10.1/32, desired]
      - [10.255.99.1/32, stale]
simulate:
  - caption: "What-if: ctrl merges frr-zebra:zebra with only 10.255.10.1/32. Merge adds, so 10.255.99.1/32 survives."
    send:
      - {from: ctrl, to: r1, label: "merge 10.255.10.1/32", color: "#e8590c"}
    ports: {r1:eth1: {text: "stale IP remains", tone: warn}}
  - caption: "Task 2: ctrl replaces frr-zebra:zebra with only 10.255.10.1/32."
    send:
      - {from: ctrl, to: r1, label: "replace zebra", color: "#2b8a3e"}
    ports: {r1:eth1: {text: "exact intent", tone: ok}}
    tables:
      "r1: lo0 ipv4-addrs":
        del: [10.255.99.1/32]
```

### What if you send a merge instead of a replace?

Run the `merge` first and see for yourself that `10.255.99.1` does not disappear:

```bash on:ctrl
frr-api set merge '/frr-interface:lib/interface[name="lo0"]/frr-zebra:zebra' \
  '{"frr-zebra:zebra": {"ipv4-addrs": [{"ip": "10.255.10.1", "prefix-length": 32}], "enabled": true}}'
frr-api get config '/frr-interface:lib/interface[name="lo0"]'
```

```text
OK: committed (or nothing to change)
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "lo0-intent",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.255.10.1",
            "prefix-length": 32
          },
          {
            "ip": "10.255.99.1",
            "prefix-length": 32
          }
        ],
        "enabled": true
      }
    }
  ]
}
```

The merge did commit something: `"enabled": true` is new. On `r1`, `show mgmt commit-history` gains a line. But the stale address is still there.

**Predict:** Now send the exact same JSON with `replace` instead of `merge`. `lo0`'s `description` is not in the payload. Will it survive the replace? Why or why not?

**Task 2.** From `ctrl`, replace `lo0`'s `frr-zebra:zebra` container on `r1` with only `10.255.10.1/32` (and `"enabled": true`), removing `10.255.99.1/32`.

```bash on:ctrl
frr-api set replace '/frr-interface:lib/interface[name="lo0"]/frr-zebra:zebra' \
  '{"frr-zebra:zebra": {"ipv4-addrs": [{"ip": "10.255.10.1", "prefix-length": 32}], "enabled": true}}'
frr-api get config '/frr-interface:lib/interface[name="lo0"]'
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "lo0-intent",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.255.10.1",
            "prefix-length": 32
          }
        ],
        "enabled": true
      }
    }
  ]
}
```

And in `r1`'s kernel:

```bash on:r1
ip -br addr show lo0
```

```text
lo0              UNKNOWN        10.255.10.1/32 fe80::78dd:f5ff:fe24:4e14/64
```

### What happened

The `merge` added to the list and left `10.255.99.1` untouched. Switching to `replace` told `r1` to make `lo0`'s `frr-zebra:zebra` container match the payload **exactly**. So `zebra` deleted `10.255.99.1/32` from the interface and kept `10.255.10.1/32`, in one commit. `description: lo0-intent` survived because it lives in `frr-interface`, outside the replaced container. (`UNKNOWN` is normal for a Linux dummy interface: it has no carrier to report.)

This is why declarative automation prefers `replace` at the right scope: an interface's address container, a prefix list, a route map. The controller doesn't need to find out what an operator might have left behind before it enforces the desired state.

> **Think about it:** What happens if you run the same `replace` and forget `"enabled": true` in the JSON? (It does happen: the leaf vanishes from running, because `replace` deletes everything in the container you didn't send.)

```quiz
question: "After a replace of lo0's frr-zebra:zebra container, why did description lo0-intent survive?"
choices:
  - text: "It lives in frr-interface, outside the replaced container"
    correct: true
    why: "Replace only affects the subtree you name; scope decides what disappears."
  - text: "Descriptions are never removed by replace"
    why: "A replace at the interface level would remove it."
  - text: "mgmtd restored it from the commit history"
    why: "It was never touched."
```

```quiz
question: "lo0 has 10.255.99.1/32 and you merge 10.255.10.1/32. What does lo0 hold?"
choices:
  - text: "Both addresses"
    correct: true
    why: "Merge adds and leaves everything else alone."
  - text: "Only 10.255.10.1/32"
    why: "That's what replace does."
  - text: "Only 10.255.99.1/32"
    why: "The merge added the new address."
```

## Part 3 — Multi-path atomic set and idempotence

### One transaction across two daemons

Real network changes rarely touch a single leaf. Bringing up a new loopback `lo1` and routing towards `r2`'s loopback touches **two** parts of the YANG tree, owned by **two** daemons: `/frr-interface:lib/interface[name="lo1"]` (`zebra`) and `/frr-routing:routing` (`staticd`). If a script sent those as two separate requests and crashed in between, the router would be half-changed.

Why are there two daemons at all? FRR is built as a suite of daemons: each major protocol runs in its own process and talks to zebra, which coordinates routing decisions and talks to the data plane. FRR's documentation gives the reason: an error, crash or exploit in one protocol daemon will generally not affect the others ([FRR, About](https://docs.frrouting.org/en/latest/about.html)). The price of that isolation is that one change can span several processes, so something has to coordinate them. In FRR that coordinator is the management daemon, which its documentation says brings better control over configuration validation, commit and rollback ([FRR, MGMTd](https://docs.frrouting.org/en/latest/mgmtd.html)).

`frr-api set` takes several edits and turns them into one transaction. It stages each `mgmt edit` in a locked session. Only if every edit was accepted does it run `mgmt commit apply`. `mgmtd` then hands each daemon its part, together.

That two-step design is there for a reason you can see in the code. `vtysh -c` *carries on* after a refused command. So putting `mgmt commit apply` at the end of the same command line would commit the edits that were accepted, and silently drop the one that wasn't. A gNMI server does this check inside one RPC; a client of a CLI has to do it itself.

Every path is also keyed (`[name="lo1"]`, the address `ip` + `prefix-length`, the route's `prefix`). So sending the same request again is **idempotent**.

```show
title: One atomic set creates lo1 and its route, idempotently
text: "Simulated. ctrl bundles two YANG paths in one request; re-running it changes nothing."
tables:
  "r1: state":
    columns: [branch, value]
    rows:
      - ["/frr-interface:lib/interface[lo1]", "(absent)"]
      - ["/frr-routing:routing static", "(none)"]
simulate:
  - caption: "ctrl stages two merges: lo1 (zebra) and a static route to 10.255.0.2/32 (staticd)."
    send:
      - {from: ctrl, to: r1, label: "stage lo1 + route", color: "#1c7ed6"}
    ports: {r1:eth1: {text: "staged", tone: warn}}
  - caption: "Both edits were accepted, so ctrl commits. mgmtd applies both daemons' parts in one transaction."
    send:
      - {from: ctrl, to: r1, label: "commit apply", color: "#2b8a3e"}
    ports: {r1:eth1: {text: "lo1 up", tone: ok}}
    tables:
      "r1: state":
        set:
          - ["/frr-interface:lib/interface[lo1]", "10.255.20.1/32 (api-managed)"]
          - ["/frr-routing:routing static", "10.255.0.2/32 via 10.0.1.1"]
  - caption: "Idempotence check: ctrl sends the same request again. OK, and no new commit."
    send:
      - {from: ctrl, to: r1, label: "set (repeat)", color: "#1c7ed6"}
      - {from: r1, to: ctrl, label: "OK, nothing to change", color: "#2b8a3e", at: 0.7}
```

**Predict:** This set uses `merge`, not `replace`. Suppose someone added a second address to `lo1` between your two runs. Would the second run remove it? Why or why not?

**Task 3.** From `ctrl`, send a single `frr-api set` that creates `lo1` (description `api-managed`, IPv4 `10.255.20.1/32`, `enabled`) and adds a static route to `10.255.0.2/32` via `10.0.1.1`. Then run the exact same command a second time to confirm idempotence.

Write the two pieces of intent as files first. The route's JSON is long because the one-line `ip route` command really is this deep a tree (you saw it staged in `auto-yang-frr`):

```bash on:ctrl
cat > /root/intent/lo1.json <<'JSON'
{"frr-interface:interface": [{"name": "lo1", "description": "api-managed",
  "frr-zebra:zebra": {"ipv4-addrs": [{"ip": "10.255.20.1", "prefix-length": 32}], "enabled": true}}]}
JSON
cat > /root/intent/route.json <<'JSON'
{"frr-routing:routing": {"control-plane-protocols": {"control-plane-protocol": [
  {"type": "frr-staticd:staticd", "name": "staticd", "vrf": "default",
   "frr-staticd:staticd": {"route-list": [
     {"prefix": "10.255.0.2/32", "src-prefix": "::/0", "afi-safi": "frr-routing:ipv4-unicast",
      "path-list": [{"table-id": 0, "distance": 1, "frr-nexthops": {"nexthop": [
        {"nh-type": "ip4", "vrf": "default", "gateway": "10.0.1.1", "interface": "(null)"}]}}]}]}}]}}}
JSON
frr-api set merge '/frr-interface:lib/interface[name="lo1"]' @/root/intent/lo1.json \
            merge '/frr-routing:routing' @/root/intent/route.json
```

```text
OK: committed (or nothing to change)
```

The `nexthop` list is keyed by `nh-type`, `vrf`, `gateway` *and* `interface`. So even a next hop with no interface needs a value there: FRR stores the literal `"(null)"`, which you saw in the candidate in `auto-yang-frr`. Run the same `frr-api set` line again, then check on `r1`:

```on:r1
show mgmt commit-history
show ip route 10.255.0.2/32
show interface lo1 json
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
Last 10 commit history:
Slot Commit-ID               Commit-Record-Time
   0 20261201194927800257019 2026-12-01T19:49:27,800257019
   1 20261201194918540242347 2026-12-01T19:49:18,540242347
   2 20261201194917346487930 2026-12-01T19:49:17,346487930
   3 20261201194851745011916 2026-12-01T19:48:51,745011916
Routing entry for 10.255.0.2/32
  Known via "static", distance 1, metric 0, best
  Last update 00:00:01 ago
  * 10.0.1.1, via eth2, weight 1

{
  "lo1":{
    "administrativeStatus":"up",
    "operationalStatus":"up",
    ...
    "description":"api-managed",
```

### What happened

Both edits were staged and committed in a single transaction: slot 0 in the history is the whole of Task 3, interface and route together. (Slot 1 is your Task 2 replace, slot 2 the what-if merge, slot 3 `r1`'s startup configuration.) The second run printed the same `OK`, but the history did **not** grow: `mgmtd` compared the new candidate with running, found nothing to change, and recorded no commit. No duplicates, no interface flap.

A `merge` only adds, though. It would not have removed an extra address that someone added in between; only a `replace` at the right scope does that (Part 2).

### What if one edit in the set is bad?

Send a set whose first edit is fine and whose second has an impossible prefix length:

```bash on:ctrl
frr-api set merge '/frr-interface:lib/interface[name="lo2"]' \
  '{"frr-interface:interface": [{"name": "lo2", "description": "half-done"}]}' \
  merge '/frr-routing:routing' \
  '{"frr-routing:routing": {"control-plane-protocols": {"control-plane-protocol": [{"type": "frr-staticd:staticd", "name": "staticd", "vrf": "default", "frr-staticd:staticd": {"route-list": [{"prefix": "10.255.0.9/33", "src-prefix": "::/0", "afi-safi": "frr-routing:ipv4-unicast"}]}}]}}}'
frr-api get config '/frr-interface:lib/interface[name="lo2"]'
```

```text
% YANG error(s):
 Path: Data location "/frr-routing:routing/control-plane-protocols/control-plane-protocol[type='frr-staticd:staticd'][name='staticd'][vrf='default']/frr-staticd:staticd/route-list/prefix", line number 1.
 Error: Invalid union value "10.255.0.9/33" - no matching subtype found:
    libyang 2 - ipv4-prefix, version 1: Unsatisfied pattern - "10.255.0.9/33" does not conform to "(([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])/(([0-9])|([1-2][0-9])|(3[0-2]))".
    libyang 2 - ipv6-prefix, version 1: Unsatisfied pattern - "10.255.0.9/33" ...

 (for MESSAGE_EDIT_REQ, client vty-mgmtd-52)
FAILED: candidate aborted, nothing committed
(null)
```

`prefix` is a YANG *union* of IPv4 and IPv6 prefix types. So `libyang`, the YANG library inside `mgmtd`, tries both and explains why each failed. `frr-api` saw the error after staging and ran `mgmt commit abort`, so `lo2`'s valid description never reached running. That is the all-or-nothing behavior of a gNMI `Set`, rebuilt from a CLI and a careful client.

That combination (one transaction across paths, `replace` for drift-free subtrees, and idempotence) is what makes unattended network automation safe to retry.

<details class="deeper"><summary>Going deeper: gNMI vs NETCONF and RESTCONF, and FRR's own gRPC</summary>

Three model-driven protocols share the same YANG models:

- **NETCONF** (RFC 6241): runs over SSH (port 830) using XML; supports explicit candidate locking, `validate`, `confirmed-commit`, and rollback. `mgmtd`'s `merge`/`replace`/`create`/`delete`/`remove` verbs come from its `edit-config` operation.
- **RESTCONF** (RFC 8040): maps YANG paths onto standard HTTP or HTTP Secure (HTTPS) verbs (`GET`, `PUT`, `PATCH`, `DELETE`) with JSON or XML.
- **gNMI**: runs over gRPC and HTTP/2 with Protocol Buffers and `JSON_IETF`; unifies configuration (`Get`/`Set`) and streaming telemetry (`Subscribe`) in one protocol.

FRR's developer documentation describes `mgmtd` as the place where front ends like these are meant to plug in; today its front ends are `vtysh` and a local Unix socket. FRR can also be built with a gRPC module of its own (an FRR-specific API, not gNMI), but this lab's FRR image is not built with it.

</details>

```quiz
question: "You run the same frr-api set twice. Does the commit history grow on the second run?"
choices:
  - text: "No; mgmtd finds nothing to change and records no commit"
    correct: true
    why: "Idempotent: same desired state, no new transaction."
  - text: "Yes, by one identical commit"
    why: "mgmtd compares candidate with running first and skips empty commits."
  - text: "Yes, and lo1 gets a second address"
    why: "Keyed list entries can't duplicate."
```

```quiz
question: "One edit in a two-edit set has a /33 prefix. What happens to lo2's valid description?"
choices:
  - text: "It never reaches running; frr-api aborts the candidate"
    correct: true
    why: "All or nothing, as a gNMI Set would behave."
  - text: "It is committed, and only the route fails"
    why: "That would be a half-change; the client aborts the whole set."
  - text: "It stays staged for the next set"
    why: "The abort clears the candidate."
```

## Implementation notes

- **No gNMI in FRR.** FRR 10.4 has no gNMI server, and the lab doesn't pretend: no gRPC, no `gnmic`, no TLS. `frr-api` maps the gNMI operations onto `mgmtd` over SSH; the mapping table in Concepts shows the equivalent gNMI call for each step.
- **`frr-api` is a teaching client.** It opens one SSH connection per request, cannot stream, and puts JSON on a command line (it compacts it with `jq -c`, so the CLI sees one token). Real controllers use a library and a proper protocol.
- **`vtysh -c` does not stop on errors.** It runs every `-c` command even after one is refused, and still exits `0`. That's why `frr-api set` commits in a separate step, and why scripts that drive `vtysh` must check its output, not its exit code.
- **Idempotence is visible.** `mgmtd` records a commit only when running actually changes, so a repeated request leaves `show mgmt commit-history` as it was.
- **What `mgmtd` covers.** In FRR 10.4, `mgmtd` manages `zebra` (interfaces, addresses) and `staticd` (static routes). Border Gateway Protocol (BGP) and Open Shortest Path First (OSPF) configuration is not in its datastores yet, so `frr-api` can't set it.

## Summary

- You opened the management path on a router to an automation host, then discovered its models and
  read configuration and state as structured data. The lab used SSH, because FRR has no gNMI server.
- gNMI gives a program four typed operations: Capabilities, Get, Set and Subscribe. This lab's small
  client maps the first three onto FRR's own commands.
- A read names its view. Asking for a state value from the configuration view returned nothing on
  FRR, where a gNMI server would return an error.
- A merge added to the address list and left the stale address in place. A replace of the same
  container removed it.
- A replace changes only what is under the path it names, so the scope you choose decides what it
  can delete.
- You sent an interface and a static route, owned by two daemons, as one transaction. A set with one
  bad edit changed nothing.
- Sending the same request again left the router in the same state, and FRR recorded no new commit.
  That makes a retry safe.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| gNMI | A dedicated API for programs, built on gRPC, that this lab imitates over SSH | What gNMI is, and what stands in for it here |
| Host key | The key a router proves its identity with; the client records it on first contact | What gNMI is, and what stands in for it here |
| gRPC | A remote procedure call framework that carries binary messages over HTTP/2 | What gNMI is, and what stands in for it here |
| Capabilities | Asks which gNMI version, models and encodings the target supports | Capabilities, Get, and JSON_IETF encoding |
| Get | Reads one or more paths from a chosen view: configuration, state or both | Capabilities, Get, and JSON_IETF encoding |
| JSON_IETF | The JSON encoding of YANG data that RFC 7951 defines | Capabilities, Get, and JSON_IETF encoding |
| Set | Changes configuration in a single atomic transaction | Capabilities, Get, and JSON_IETF encoding |
| Merge | FRR's name for gNMI's update: adds or changes what you send and leaves the rest | Atomic Set: delete, replace, update, and idempotence |
| Replace | Makes a subtree match the payload exactly, deleting what is missing from it | Atomic Set: delete, replace, update, and idempotence |
| Idempotence | Applying the same request once or ten times leaves the router in the same state | Atomic Set: delete, replace, update, and idempotence |
| Replace scope | How high in the tree the path points, which decides what a replace can delete | Part 2 — Merge versus replace |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-gnmi-frr
```

## Further consideration

1. A gNMI `SetRequest` contains a `delete` for an old static route, a `replace` for a prefix list, and an `update` for a description. In what order does the gNMI server execute them, and why does the specification fix that order? In what order would `frr-api` stage them?
2. Replacing `/frr-interface:lib/interface[name="eth2"]` when you only meant to replace its `frr-zebra:zebra` container would wipe out the interface's description too. How do you choose the right replace boundary?
3. `frr-api` stages, then commits in a second SSH session. What could another operator do between those two steps, and what would end up in the commit? How does a single gNMI `Set` (or `mgmt edit ... lock commit`) avoid that window?
4. Compare pushing a 50-router change with `frr-api set` (atomic per router) against a human pasting CLI commands over SSH. What failure modes does the transaction eliminate, and what failure modes remain across *multiple* routers?

## Reference

- [OpenConfig gNMI Specification §2.2.2, §3.2–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `PathElem` wire encoding, `Capabilities`, `Get`, `Set`, operation ordering (`delete` → `replace` → `update`), and atomicity (Concepts, Parts 1–3).
- [OpenSSH release notes](https://www.openssh.org/releasenotes.html): OpenSSH 10.0 uses `mlkem768x25519-sha256` by default for key agreement (Going deeper).
- [RFC 7951](https://www.rfc-editor.org/rfc/rfc7951.html): JSON Encoding of Data Modeled with YANG (`JSON_IETF`) (Concepts, Parts 1–2).
- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html), [RFC 4252](https://www.rfc-editor.org/rfc/rfc4252.html), [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253.html): SSH architecture, user authentication and transport, including the RFC 4253 version string (§4.2) and the unencrypted KEXINIT algorithm lists (§7.1) (Part 1, Going deeper).
- [RFC 6242](https://www.rfc-editor.org/rfc/rfc6242.html): NETCONF over SSH (Part 1, Going deeper).
- [RFC 6241 §7.2](https://www.rfc-editor.org/rfc/rfc6241.html#section-7.2): NETCONF `edit-config` operations `merge`, `replace`, `create`, `delete`, `remove` (Concepts, Part 2).
- [FRR MGMTd (Management Daemon)](https://docs.frrouting.org/en/latest/mgmtd.html): `mgmt edit`, `mgmt commit`, `show mgmt get-data`, `show mgmt datastore-contents` (Parts 1–3).
- [FRR MGMTD Development](https://docs.frrouting.org/projects/dev-guide/en/latest/mgmtd-dev.html): `mgmtd`'s front-end and back-end design (Going deeper).
- [Ylönen, "SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.ps): SSH first published July 1995; intended as a replacement for rsh, rlogin, rcp, rdist and telnet (Concepts: what gNMI is).
- T. Ylonen and C. Lonvick, editor, ["RFC 4251: The Secure Shell (SSH) Protocol Architecture"](https://www.rfc-editor.org/rfc/rfc4251.html), January 2006 (Concepts: what gNMI is).
- [OpenConfig home page](https://www.openconfig.net/): an open source project led by an Operator Working Group; [OpenConfig gNMI Specification, front matter](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): contributors list (Introduction; Concepts: what gNMI is).
- [FRR, About](https://docs.frrouting.org/en/latest/about.html): a suite of daemons, each major protocol in its own daemon talking to zebra; an error, crash or exploit in one generally not affecting the others; [FRR, MGMTd](https://docs.frrouting.org/en/latest/mgmtd.html), introduction: better control over configuration validation, commit and rollback (Part 3: one transaction across two daemons).
