# ncclient: NETCONF to srl1, candidate and commit

## Introduction

**What it is.** So far every script has only read. Changing a router from a script is where automation pays off, and where a half-applied change hurts most. The Network Configuration Protocol (NETCONF) was designed for exactly that: configuration as structured data, changed in a scratch copy and applied in one step.

**The problem it solves.** Picture a network team in 2002 with a hundred routers to change. The standard management protocol, the Simple Network Management Protocol (SNMP), was not a full answer for configuration. The alternative was a program that typed into each router's command-line interface (CLI) and read the text back, which breaks as soon as the text changes. That year operators and protocol developers met at a workshop on network management. Its report, Request for Comments (RFC) 3535, records that using the CLI as a programmatic interface "is troublesome because of parsing complexities" ([RFC 3535 §2.4](https://www.rfc-editor.org/rfc/rfc3535.html)).

The same report explains SNMP's gap. SNMP worked reasonably well for monitoring devices, but standard Management Information Base (MIB) modules often lacked writable objects for configuration, and a device's complete configuration usually couldn't be retrieved over SNMP ([RFC 3535 §2, §2.1 and §4](https://www.rfc-editor.org/rfc/rfc3535.html)).

The operators' list of needs reads like a plan for this lab ([RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)). They wanted:

- a clear line between configuration and state data;
- transactions across several devices;
- a way to dump and restore a whole configuration;
- a split between distributing a configuration and activating it.

You'll meet each idea below: get-config reads configuration only, and the candidate separates sending a change from making it live.

**The story so far.** `py-primer` tells how network automation began with scripts that typed into the
command line. What follows is NETCONF's own story.

**Where it came from.** From 4 to 6 June 2002 the Internet Architecture Board, which oversees the Internet's standards work, gathered operators and protocol developers at a workshop in Reston, Virginia, to talk about network management. J. Schoenwaelder wrote its report, RFC 3535. The workshop recommended that standards work focus on configuration, and on technologies based on the Extensible Markup Language (XML) ([RFC 3535 §6](https://www.rfc-editor.org/rfc/rfc3535.html)).

**From the workshop to NETCONF.** "Based on these directions, the NETCONF working group was formed", as P. Shafer of Juniper Networks tells the story in RFC 6244 (June 2011), and the Internet Engineering Task Force (IETF) built NETCONF ([RFC 6244 §1](https://www.rfc-editor.org/rfc/rfc6244.html#section-1)).

Its first version, RFC 4741, came out in December 2006 with R. Enns of Juniper Networks as editor ([RFC 4741](https://www.rfc-editor.org/rfc/rfc4741.html)). RFC 6241 replaced it in June 2011, edited by R. Enns (Juniper Networks), M. Bjorklund (Tail-f Systems), J. Schoenwaelder (Jacobs University) and A. Bierman (Brocade) ([RFC 6241](https://www.rfc-editor.org/rfc/rfc6241.html)).

**What it sends.** RFC 6241, which defines it, describes the Extensible Markup Language (XML) as "the lingua franca of interchange", with a fully specified encoding for nested content, and says the protocol keeps configuration and state apart: one operation reads configuration only, another reads both ([RFC 6241 §1 and §1.4](https://www.rfc-editor.org/rfc/rfc6241.html#section-1.4)).

**Over Secure Shell (SSH).** RFC 6242, which runs NETCONF over SSH and gives it its own port, was written by M. Wasserman of Painless Security in June 2011 ([RFC 6242](https://www.rfc-editor.org/rfc/rfc6242.html)).

**Where this lab fits.** This is the fifth and last lab of the "Python for network automation" series
in the `auto-python` module, after `py-net-scale`, and the first that changes a router. It uses srl1's
datastores from `py-net-api`. `py-troubleshooting` ends the module, and `auto-yang` and `auto-gnmi`, in
the next module, teach the data model and the other model-driven interface.

## Before you start

- `py-net-api`: requests, an application programming interface (API) that answers in JavaScript Object Notation (JSON), datastores (`state`, `running`, `candidate`) and handling errors.
- `auto-yang` and `auto-gnmi` teach SR Linux's YANG (Yet Another Next Generation) model and gNMI, the other model-driven interface. This lab explains what it uses.

From the earlier labs you also need the Secure Shell (SSH) host key, which proves which machine answered, and the known-hosts file a client checks it against. A *YANG model* here is a description, written in the YANG modeling language, of a router's configuration and state data ([YANG 1.1 specification](https://www.rfc-editor.org/rfc/rfc7950.html)).

## Scenario

In this lab you open a NETCONF session to srl1 with ncclient, read an interface's configuration, and change its description through the candidate datastore and a commit.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Linux with Python 3.13, ncclient 0.6 and lxml 5.4 | the controller | `eth1` `192.168.0.10/24` |
| `r1` | FRRouting (FRR) 10.4, autonomous system (AS) 65001 | router | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, AS65002 | router | `eth1` `192.168.0.2/24` |
| `srl1` | Nokia SR Linux 25.10, AS65003 | router; NETCONF on port 830 | `e1-1` `192.168.0.3/24` |

srl1's `ethernet-1/2` is its link to r2, `10.0.2.1/31`; it has no description yet. srl1 serves NETCONF on Transmission Control Protocol (TCP) port 830 in its default network instance (`system netconf-server lab` in its configuration), with the same test login as its API.

## Concepts for this lab

### NETCONF in four layers

NETCONF, defined in Request for Comments (RFC) 6241, is a protocol for reading and changing a device's configuration as data. RFC 6241 §1.2 draws it in four layers:

| Layer | What it is | In this lab |
|---|---|---|
| Content | the configuration and state data itself, laid out by a YANG model | `<interface><name>ethernet-1/2</name>…` |
| Operations | what you ask for: `<get-config>`, `<edit-config>`, `<commit>`, `<lock>` … | Parts 2 and 3 |
| Messages | every operation is an `<rpc>`, every answer an `<rpc-reply>` with the same `message-id` | ncclient numbers them for you |
| Secure transport | the encrypted channel | Secure Shell (SSH) |

Everything is **XML** (Extensible Markup Language): data in nested, named tags, `<description>to r2</description>`. A tag can carry a **namespace**, a URL-like name in `xmlns="…"`, which says which YANG model the tag comes from; two models can both have an `<interface>` and the namespace tells them apart. srl1's interfaces model is `urn:nokia.com:srlinux:chassis:interfaces`.

### Over SSH, on port 830

NETCONF runs inside SSH as an SSH **subsystem** called `netconf`, on TCP port 830 by default (RFC 6242 §3). So it gets SSH's encryption and login for free, and the device sends no shell: the session speaks only NETCONF. Right after the login both sides send a `<hello>` listing their **capabilities**, the optional features they support, such as `:candidate` (RFC 6241 §8.1). A client looks at the server's list before it uses a feature.

Why a port of its own, when SSH already listens on 22? RFC 6242 gives the reason: the dedicated port is there "in order to allow NETCONF traffic to be easily identified and filtered by firewalls and other network devices" ([RFC 6242 §3](https://www.rfc-editor.org/rfc/rfc6242.html#section-3)). Its security section names the cost in the same breath: the fixed port also lets attackers pick NETCONF traffic out more easily ([RFC 6242 §6](https://www.rfc-editor.org/rfc/rfc6242.html#section-6)). The same section says the client must verify and authenticate the server's identity before it sends a password or any configuration, which is the check this lab's host-key shortcut skips (Security lens).

<details class="deeper"><summary>Going deeper: where one message ends, and why base 1.1 changed it</summary>

Inside the SSH channel, NETCONF messages follow each other as one stream of bytes, so the receiver needs a way to tell where one message ends. The first version of NETCONF over SSH marked the end of every message with the six characters ]]>]]>. RFC 6242 explains what went wrong: that sequence "can legally appear in XML attributes, comments, and processing instructions", so a message could seem to end too early ([RFC 6242 §4.1](https://www.rfc-editor.org/rfc/rfc6242.html#section-4.1)). Its security section adds that the sequence, sent on purpose inside a message, can cause operational problems and opens room for attacks ([RFC 6242 §6](https://www.rfc-editor.org/rfc/rfc6242.html#section-6)).

The fix is **chunked framing**: each message is sent as one or more chunks, and each chunk starts with a line holding a hash sign and its size in decimal octets, so the receiver counts bytes instead of searching for a marker. A line with two hash signs ends the message. It is used when both peers advertise the base 1.1 capability; the old end-of-message marker is kept for peers that don't, and for the opening hello message, where both sides still use it ([RFC 6242 §4.2 and §4.3](https://www.rfc-editor.org/rfc/rfc6242.html#section-4.2)). So the base 1.1 line that caps.py prints also tells you which framing srl1 can use.

</details>

### Datastores, and why there is a candidate

A **datastore** is a complete copy of the configuration. NETCONF names them:

| Datastore | Holds |
|---|---|
| `running` | the configuration the device uses now |
| `candidate` | a scratch copy you change freely; nothing happens until `<commit>` copies it into running (RFC 6241 §8.3) |
| `startup` | what is loaded at boot (SR Linux: `/etc/opt/srlinux/config.json`) |

The candidate is what makes a change safe. You put all the edits of one change into it, the device checks the whole result, and `<commit>` applies all of it or nothing. It's like writing a change in a draft and handing it in once, instead of editing the live document line by line.

SR Linux's candidate for NETCONF is **shared**: one candidate for every NETCONF client and command-line interface (CLI) user, and a commit applies everything in it, whoever made it (Nokia, "NETCONF"). So a script takes a `<lock>` on the candidate first: while it holds the lock, nobody else can change the candidate, and the lock fails if someone has uncommitted changes in it.

This isn't an SR Linux quirk; the standard expects it. RFC 6241 says the candidate "can be shared among multiple sessions", and that unless a client knows otherwise it must assume other sessions can change the candidate at the same time ([RFC 6241 §8.3.1](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.3.1)). The lock is the standard's answer. It lets a client make a change without fear of interaction with other clients, and the RFC means locks to be short-lived ([RFC 6241 §7.5](https://www.rfc-editor.org/rfc/rfc6241.html#section-7.5)). That is the trade-off: while your script holds the lock, the server must refuse changes to the candidate from every other session, so lock, edit, commit and let go, as set_desc.py does.

### What SR Linux supports

From Nokia's NETCONF page for SR Linux: XML only, subtree filters but no XPath filters, no notifications, the candidate and confirmed-commit capabilities, and locks on candidate and running. ncclient is a Python library that speaks NETCONF over SSH (using Paramiko, like Netmiko): `manager.connect()` opens the session and does the hello, and each operation is a method.

## Part 1 — The session and the hello

### The idea

Before you send any operation, open the session and look at what srl1 offers. If the list has no `:candidate`, the rest of the lab would need another way to change configuration.

```show
title: NETCONF between ctl and srl1
text: "Run python3 caps.py while this card is live: SSH on port 830, then the two hellos and the close inside it."
live:
  link: ctl:eth1
  filter: NETCONF
```

```show
title: "Opening a NETCONF session"
text: "What manager.connect() does before your first operation: SSH on port 830, the netconf subsystem, then a hello each way."
simplifies: "The SSH key exchange and login take several packets and are drawn as one message; inside SSH everything is encrypted, so the labels name what each message carries. The order is RFC 6242 §3 and RFC 6241 §8.1; the values are caps.py's."
scene:
  type: ladder
  parties: [{ctl: "ctl · caps.py"}, {srl1: "srl1 · NETCONF :830"}]
  from: "py-net-netconf, caps.py with ncclient 0.6 against SR Linux 25.10"
simulate:
  - caption: "ncclient opens TCP port 830 on 192.168.0.3 and runs SSH: srl1 shows its host key (not checked here, hostkey_verify=False), the two agree on encryption, and ctl logs in as admin."
    send:
      - {from: ctl, to: srl1, label: "TCP :830, SSH handshake"}
      - {from: srl1, to: ctl, label: "host key, encryption agreed", at: 0.4}
      - {from: ctl, to: srl1, label: "login admin", at: 0.8}
  - caption: "Inside SSH it asks for the subsystem called netconf. srl1 starts a NETCONF server for this session; there is no shell to type into (RFC 6242 §3)."
    send: [{from: ctl, to: srl1, label: "subsystem netconf"}]
  - caption: "Both sides send a hello listing what they support, their capabilities. srl1's hello also gives the session its number. caps.py counts 369 capabilities and finds :candidate and base 1.1 among them."
    send:
      - from: srl1
        to: ctl
        label: "<hello> capabilities + session-id"
        pdu: {proto: NETCONF hello, session-id: "18", capabilities: "369", candidate: "yes", base 1.1: "yes"}
        tag: [session-id, capabilities]
      - {from: ctl, to: srl1, label: "<hello> ncclient's capabilities", at: 0.5}
    mark: {ctl: "session 18, 369 caps"}
  - caption: "When the with block ends, ncclient sends close-session; srl1 answers ok, and SSH closes. From the hello to here, every message was an rpc or an rpc-reply."
    send:
      - {from: ctl, to: srl1, label: "<close-session>"}
      - {from: srl1, to: ctl, label: "<ok/>", at: 0.5}
```

**Predict.** `hostkey_verify=False` below tells ncclient not to check srl1's host key against a known-hosts file. What would happen without it, given that ctl has never seen srl1's key?

**Task 1.** Write `/root/py/netconf/caps.py` and run it:

```bash on:ctl
cd /root/py/netconf
cat > caps.py <<'EOF'
# caps.py: open a NETCONF session to srl1 and read what its hello offers
import json
from ncclient import manager

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]

with manager.connect(host="192.168.0.3", port=830,
                     username=login["username"], password=login["password"],
                     hostkey_verify=False, timeout=10) as m:
    caps = list(m.server_capabilities)
    print("session", m.session_id, "- srl1 offers", len(caps), "capabilities")
    print("candidate:", "yes" if ":candidate" in m.server_capabilities else "no")
    print("base 1.1:", "yes" if ":base:1.1" in m.server_capabilities else "no")
EOF
python3 caps.py
```

| Line | What it does |
|---|---|
| `manager.connect(host=…, port=830, …)` | SSH to port 830, the `netconf` subsystem and the hello; returns a **manager**, the session object |
| `hostkey_verify=False` | skips the host-key check (Security lens) |
| `timeout=10` | seconds to wait for each reply |
| `m.server_capabilities` | the capabilities from srl1's hello; `list()` makes a plain list of them |
| `":candidate" in m.server_capabilities` | ncclient accepts the short name of a standard capability |
| `"yes" if … else "no"` | a conditional expression, as in `py-net-scale`: one value if the test is true, the other if not |

### What happened

```text
session 18 - srl1 offers 369 capabilities
candidate: yes
base 1.1: yes
```

srl1's hello lists the NETCONF base versions, the optional features and one entry per YANG module it supports, which is why the count is large. `:candidate` is there, so the candidate-and-commit workflow of Part 3 is available. The session id identifies this session on srl1; yours will differ, as srl1 counts every session since it started.

The Predict: ncclient would refuse to connect, because it couldn't confirm that the server is really srl1. That check is what stops a machine in the middle from collecting your password; the lab skips it only because the key is new on every deploy.

```quiz
question: "Why does a NETCONF client read the server's capabilities before it sends edit-config to the candidate?"
choices:
  - text: "The candidate datastore is optional: only a server that lists :candidate has one"
    correct: true
    why: "RFC 6241 makes candidate a capability; a server without it takes edits on running or not at all."
  - text: "The hello carries the password, so it must be read first"
    why: "The login happened in SSH, before NETCONF started; the hello carries only capabilities and the session id."
  - text: "To learn the server's IP address"
    why: "The client already knew it: it connected to that address."
```

## Part 2 — Reading configuration: get-config and a subtree filter

### The idea

`<get-config>` returns configuration from one datastore. Without a filter it returns all of it, thousands of lines. A **subtree filter** is a piece of XML shaped like the part you want: it says "only interfaces, and only the one named ethernet-1/2" (RFC 6241 §6). The reply has the same shape, filled in.

The filter, and what each part means:

```text
<interface xmlns="urn:nokia.com:srlinux:chassis:interfaces">   <- which model, which list
  <name>ethernet-1/2</name>                                     <- a match: only this key
</interface>
```

The reply is XML, and lxml, the XML library ncclient uses, finds values in it with paths like `i:subinterface/i:ipv4/i:address/i:ip-prefix`. The `i:` prefix stands for the interfaces namespace: in XML, a tag's full name includes its namespace, so a search without it finds nothing.

```show
title: "get-config with a subtree filter"
text: "One rpc and its rpc-reply: the filter says which part of the running configuration to send, and the reply has the same shape, filled in."
simplifies: "Inside SSH everything is encrypted, so the labels name the XML each message carries, trimmed to the parts get_intf.py reads. ncclient gives each rpc a message-id that its reply repeats; it is not shown."
scene:
  type: ladder
  parties: [{ctl: "ctl · get_intf.py"}, {srl1: "srl1 · NETCONF :830"}]
  from: "py-net-netconf, get_intf.py with ncclient 0.6 and lxml 5.4 against SR Linux 25.10"
simulate:
  - caption: "In an open session, ctl sends an rpc: get-config from the running datastore, with a filter shaped like the part it wants: the interfaces model's interface list, only the entry named ethernet-1/2."
    send:
      - from: ctl
        to: srl1
        label: "<rpc><get-config> running + filter"
        pdu: {proto: NETCONF rpc, operation: get-config, source: running, filter: subtree, xmlns: "urn:nokia.com:srlinux:chassis:interfaces", name: ethernet-1/2}
        tag: [operation, name]
  - caption: "srl1 matches the filter against its running configuration and sends back only that interface, with all its children: admin-state and subinterface 0 with its IPv4 address."
    send:
      - from: srl1
        to: ctl
        label: "<rpc-reply><data> ethernet-1/2 only"
        pdu: {proto: NETCONF rpc-reply, name: ethernet-1/2, admin-state: enable, subinterface: "0", ip-prefix: 10.0.2.1/31}
        tag: [admin-state, ip-prefix]
    mark: {ctl: "enable 10.0.2.1/31"}
  - caption: "What if the filter has no xmlns? RFC 6241 §6.2.1 makes it a wildcard over every namespace srl1 supports. Measured in this lab: the reply still holds ethernet-1/2, and the script prints the same line."
    send:
      - {from: ctl, to: srl1, label: "<get-config> filter without xmlns"}
      - {from: srl1, to: ctl, label: "<rpc-reply> same ethernet-1/2", at: 0.5}
    mark: {ctl: "same line printed"}
```

**Predict.** What does srl1 return for `ethernet-1/2` if the filter's `xmlns` is left out?

**Task 2.** Write `/root/py/netconf/get_intf.py`, which reads ethernet-1/2 from the running datastore and prints its name, admin state and address:

```bash on:ctl
cd /root/py/netconf
cat > get_intf.py <<'EOF'
# get_intf.py: read ethernet-1/2's configuration from srl1's running datastore over NETCONF
import json
from ncclient import manager

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]

NS = {"i": "urn:nokia.com:srlinux:chassis:interfaces"}
FILTER = """
<interface xmlns="urn:nokia.com:srlinux:chassis:interfaces">
  <name>ethernet-1/2</name>
</interface>
"""

with manager.connect(host="192.168.0.3", port=830,
                     username=login["username"], password=login["password"],
                     hostkey_verify=False, timeout=10) as m:
    reply = m.get_config(source="running", filter=("subtree", FILTER))

intf = reply.data_ele.find("i:interface", NS)
name = intf.findtext("i:name", namespaces=NS)
state = intf.findtext("i:admin-state", namespaces=NS)
prefix = intf.findtext("i:subinterface/i:ipv4/i:address/i:ip-prefix", namespaces=NS)
print(name, state, prefix)
EOF
python3 get_intf.py
```

| Line | What it does |
|---|---|
| `NS = {"i": "urn:…:interfaces"}` | a short prefix for the namespace, used in every search |
| `FILTER = """…"""` | a string in triple quotes may span several lines |
| `m.get_config(source="running", filter=("subtree", FILTER))` | sends `<get-config>` on running with this subtree filter |
| `reply.data_ele` | the `<data>` element of the reply, already parsed by lxml |
| `.find("i:interface", NS)` | the first `<interface>` in the interfaces namespace |
| `.findtext(path, namespaces=NS)` | the text inside the element at that path, or `None` if there is none |

To see the whole reply, add `print(reply.xml)` after the `get_config` line.

### What happened

```text
ethernet-1/2 enable 10.0.2.1/31
```

The reply held only ethernet-1/2, with its children: `admin-state`, and a `subinterface` with index 0 whose `ipv4` block has the address. The path walked those levels as you walked dictionaries in `py-net-basics`, one name at a time, each with its namespace.

The Predict: the same interface. RFC 6241 §6.2.1 makes a filter element with no namespace a wildcard: the server must try every namespace it supports. srl1 does exactly that (measured: with `xmlns` taken out of the filter, the reply still holds ethernet-1/2 and the script prints the same line). The namespace is still worth writing, because it says which model you mean: where two models both have an `<interface>`, a filter without one matches both. The searches in the reply are a different matter, as the quiz below shows.

```quiz
question: "The reply is in hand, but intf.findtext(\"admin-state\") without the i: prefix returns None. Why?"
choices:
  - text: "In the reply, admin-state is in the interfaces namespace, and a name without a prefix looks for a tag with no namespace"
    correct: true
    why: "In XML a tag's full name is its namespace plus its local name; lxml matches both."
  - text: "admin-state is only in the state datastore"
    why: "It is configuration (you set it with admin-state enable), so running has it; the problem is the name."
  - text: "findtext only works on the first level of the reply"
    why: "It takes a path, as the ip-prefix line shows; it just needs the prefixes."
```

## Part 3 — Changing configuration: lock, edit-config, commit

### The idea

A change in three steps. **Lock** the candidate, so nobody else's edits get mixed into yours. **Edit** the candidate: here, set ethernet-1/2's description. **Commit**: srl1 checks the whole candidate and makes it the running configuration. If anything fails before the commit, running never changes.

`<edit-config>` takes a `<config>` element whose content has the same shape as the data: name the interface by its key, then the leaf (a node that holds one simple value, such as a number or a string) to set. Its default operation is **merge**: what you send is merged into what is there, so everything else on ethernet-1/2 stays as it is (RFC 6241 §7.2).

```show
title: "Candidate first, running on commit"
text: "set_desc.py's four rpcs, and the description in the two datastores after each one. Running, the configuration srl1 uses, changes only at the commit."
simplifies: "Inside SSH everything is encrypted, so the labels name each rpc. srl1's check of the whole candidate during the commit is not drawn. The order is RFC 6241 §7.5, §7.2, §8.3 and §7.6; the values are set_desc.py's and srl1's."
scene:
  - type: ladder
    parties: [{ctl: "ctl · set_desc.py"}, {srl1: "srl1 · NETCONF :830"}]
    from: "py-net-netconf, set_desc.py with ncclient 0.6 against SR Linux 25.10"
  - type: table
tables:
  "ethernet-1/2 description":
    columns: [datastore, what it is, description]
    rows:
      - [candidate, "the draft (shared)", "(none)"]
      - [running, "what srl1 uses", "(none)"]
simulate:
  - caption: "lock: srl1 gives the candidate to this session alone. While the lock holds, no other NETCONF client or CLI user can change it."
    send:
      - {from: ctl, to: srl1, label: "<lock> candidate"}
      - {from: srl1, to: ctl, label: "<ok/>", at: 0.5}
    mark: {srl1: "candidate locked"}
  - caption: "edit-config merges the new description into the candidate. Running is unchanged: at this moment info from running on srl1 still shows no description."
    send:
      - from: ctl
        to: srl1
        label: "<edit-config> candidate, merge"
        pdu: {proto: NETCONF rpc, operation: edit-config, target: candidate, interface: ethernet-1/2, description: to r2 (set over NETCONF)}
        tag: [target, description]
        new: [description]
      - {from: srl1, to: ctl, label: "<ok/>", at: 0.5}
    mark: {ctl: "edit-config: ok", "ethernet-1/2 description": {candidate: {description: warn}}}
    tables: {"ethernet-1/2 description": {set: [[candidate, "the draft (shared)", "to r2 (set over NETCONF)"]]}}
  - caption: "commit: srl1 checks the whole candidate and makes it running, all of it at once or nothing."
    send:
      - {from: ctl, to: srl1, label: "<commit>"}
      - {from: srl1, to: ctl, label: "<ok/>", at: 0.5}
    mark: {ctl: "commit: ok", "ethernet-1/2 description": {candidate: null, running: {description: ok}}}
    tables: {"ethernet-1/2 description": {set: [[running, "what srl1 uses", "to r2 (set over NETCONF)"]]}}
  - caption: "The with block ends, so ncclient unlocks the candidate for others. On srl1, info from running interface ethernet-1/2 description now prints the new text."
    send:
      - {from: ctl, to: srl1, label: "<unlock> candidate"}
      - {from: srl1, to: ctl, label: "<ok/>", at: 0.5}
    mark: {srl1: "running has it"}
```

**Predict.** Between the `edit-config` and the `commit`, what would `info from running interface ethernet-1/2` on srl1 show as its description?

**Task 3.** Write `/root/py/netconf/set_desc.py`, which sets ethernet-1/2's description to `to r2 (set over NETCONF)` and commits it, then run it:

```bash on:ctl
cd /root/py/netconf
cat > set_desc.py <<'EOF'
# set_desc.py: set ethernet-1/2's description on srl1's candidate datastore, then commit it to running
import json
from ncclient import manager

with open("/root/py/secrets.json") as f:
    login = json.load(f)["srlinux"]

CONFIG = """
<config xmlns="urn:ietf:params:xml:ns:netconf:base:1.0">
  <interface xmlns="urn:nokia.com:srlinux:chassis:interfaces">
    <name>ethernet-1/2</name>
    <description>to r2 (set over NETCONF)</description>
  </interface>
</config>
"""

with manager.connect(host="192.168.0.3", port=830,
                     username=login["username"], password=login["password"],
                     hostkey_verify=False, timeout=10) as m:
    with m.locked(target="candidate"):
        reply = m.edit_config(target="candidate", config=CONFIG)
        print("edit-config:", "ok" if reply.ok else reply.errors)
        reply = m.commit()
        print("commit:", "ok" if reply.ok else reply.errors)
EOF
python3 set_desc.py
```

| Line | What it does |
|---|---|
| `<config xmlns="urn:ietf:params:xml:ns:netconf:base:1.0">` | the wrapper `<edit-config>` expects, in NETCONF's own namespace |
| `with m.locked(target="candidate"):` | sends `<lock>` now and `<unlock>` when the block ends, even after an error |
| `m.edit_config(target="candidate", config=CONFIG)` | merges the change into the candidate |
| `m.commit()` | copies the candidate into running |
| `reply.ok` | `True` when the reply is `<ok/>`; otherwise `reply.errors` lists the `<rpc-error>`s |

Then read it back on srl1, from the running datastore, as a person would:

```on:srl1
info from running interface ethernet-1/2 description
```

### What happened

```text
edit-config: ok
commit: ok
```

```text
    description "to r2 (set over NETCONF)"
```

The description is in the running configuration, set by a script over a protocol that never showed a prompt. Until the commit it lived only in the candidate, so the Predict's answer is: no description yet. A person on srl1's CLI would have seen it only inside the candidate: after `enter candidate`, `info interface ethernet-1/2 description` shows the candidate's value. The lock made sure no other session could add its own half-finished changes to the candidate in between, which matters on SR Linux because the candidate is shared.

Run `python3 get_intf.py` again, and the interface still reads `ethernet-1/2 enable 10.0.2.1/31`: the merge set one leaf and left the rest alone.

<details class="deeper"><summary>Going deeper: confirmed commit and the gNMI side</summary>

srl1 also offers `:confirmed-commit:1.1`: `m.commit(confirmed=True, timeout="60")` applies the change, and srl1 rolls it back by itself unless a second, plain `commit` arrives within 60 seconds. That protects against the change that cuts off the session making it.

RFC 6241 sets the rules. If no confirming commit arrives within the timeout, "by default 600 seconds = 10 minutes", the server must revert the change. If the session that made the confirmed commit ends before then, for any reason, the server must also restore the configuration to its state before that commit, unless the commit asked to persist past the session ([RFC 6241 §8.4.1](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4.1)). The same section warns that on shared configurations the rollback can also alter or remove other sessions' changes, unless the lock was taken before the edit: one more reason for set_desc.py's lock. The 60 seconds above is the script's choice, not the default.

gNMI (`auto-gnmi`) reaches the same YANG data over gRPC with JSON encoding and can also stream state; SR Linux applies a gNMI `Set` as one transaction too. NETCONF's strengths are the explicit datastores, locks and confirmed commits.

</details>

```quiz
question: "set_desc.py's edit-config succeeds but its commit fails with an error. What is srl1's running description?"
choices:
  - text: "Unchanged: only a successful commit copies the candidate into running"
    correct: true
    why: "The edit lives in the candidate; running changes only when a commit succeeds, all of it at once."
  - text: "The new description, because edit-config already said ok"
    why: "edit-config on the candidate changes only the candidate."
  - text: "Half-set, until someone fixes it"
    why: "A commit is atomic: it applies the whole candidate or nothing."
```

## Summary

- NETCONF reads and changes a device's configuration as structured data, over SSH on its own port, 830. It keeps configuration and state apart.
- Each side opens with a hello that lists its capabilities, and a client checks that list before it uses an optional feature.
- A subtree filter is a piece of XML shaped like the part you want, and the reply comes back in the same shape, filled in. In the reply, a search must name the namespace or it finds nothing.
- The candidate is a scratch copy of the configuration. Nothing changes on the router until a commit, which applies all of the edits or none.
- SR Linux's candidate is shared by every NETCONF client and command-line user, so a script locks it first and lets go as soon as it has committed.
- You opened a session to srl1, read one interface's configuration from running, and set its description through the candidate, under a lock, with a commit.
- An edit merges by default, so your change set one value and left the rest of the interface alone.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| NETCONF | a protocol for reading and changing a device's configuration as data | NETCONF in four layers |
| XML | data in nested, named tags | NETCONF in four layers |
| Namespace | a URL-like name on a tag that says which YANG model the tag comes from | NETCONF in four layers |
| Capability | an optional feature that a side lists in its hello | Over SSH, on port 830 |
| Datastore | a complete copy of the configuration | Datastores, and why there is a candidate |
| Running | the configuration the device uses now | Datastores, and why there is a candidate |
| Candidate | a scratch copy you change freely, with no effect until the commit | Datastores, and why there is a candidate |
| Lock | keeps other sessions from changing a datastore while you work on it | Datastores, and why there is a candidate |
| Subtree filter | a piece of XML shaped like the part of the configuration you want back | Part 2 — Reading configuration: get-config and a subtree filter |
| Commit | checks the whole candidate and makes it the running configuration | Part 3 — Changing configuration: lock, edit-config, commit |
| Merge | the default edit: what you send is merged into what is there, and the rest stays | Part 3 — Changing configuration: lock, edit-config, commit |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check py-net-netconf
```

## Security lens

- `hostkey_verify=False` accepts any server, so a machine pretending to be srl1 would get the admin password. Load srl1's host key into a known-hosts file and leave the check on.
- Anyone who can open a NETCONF session as admin can change any part of the configuration in one commit. Give automation an account whose role allows only the operations and paths it needs (SR Linux's `aaa authorization role … netconf allowed-operations`).
- The shared candidate means a person's half-typed CLI change could be committed by your script. Take the lock, and check that the candidate is clean before you edit.
- On srl1, `info from state system netconf-server lab` counts the NETCONF server's active sessions, and `show system aaa authentication session` lists every login with its remote host; one you didn't start is worth a question.

## Further consideration

1. With confirmed commit, srl1 undoes a change unless it is confirmed in time. Which kinds of change would you always push that way, and what should the script do between the two commits?
2. Your script set one leaf by merge. When would you want the other edit operations, `replace` or `delete`, and what can go wrong with each?

## Reference

- [RFC 6241](https://www.rfc-editor.org/rfc/rfc6241.html): NETCONF; §1.2 the layers, §6 subtree filtering and §6.2.1 a filter element with no namespace matching every namespace, §7.2 edit-config and merge, §7.5 and §7.6 lock and unlock, §7.8 close-session, §8.1 capabilities exchange, §8.3 the candidate capability (Concepts, Parts 1–3)
- [RFC 6241](https://www.rfc-editor.org/rfc/rfc6241.html), further sections: front matter (editors R. Enns, M. Bjorklund, J. Schoenwaelder, A. Bierman; June 2011; obsoletes RFC 4741), §1 XML as "the lingua franca of interchange", §1.4 configuration and state data kept apart, §7.5 locks short-lived, §8.3.1 the candidate can be shared, §8.4.1 confirmed commit, its 600-second default and the rollback rules (Introduction, Concepts, Going deeper)
- [RFC 6242 §3](https://www.rfc-editor.org/rfc/rfc6242.html#section-3): NETCONF as the SSH subsystem `netconf` on TCP port 830 (Concepts, Part 1)
- [RFC 6242](https://www.rfc-editor.org/rfc/rfc6242.html), further sections: front matter (M. Wasserman, Painless Security, June 2011); §3 the dedicated port so firewalls can identify the traffic; §4.1–4.3 the old end-of-message marker, its problem and chunked framing; §6 security considerations, server identity and the port's cost (Introduction, Concepts, Going deeper)
- J. Schoenwaelder, [RFC 3535: Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: the workshop of 4 to 6 June 2002 in Reston, §2, §2.1 and §4 SNMP good for monitoring and its gaps for configuration, §2.4 CLI as a programmatic interface, §3 the operators' requirements, §6 the recommendations on configuration and XML (Introduction)
- P. Shafer, [RFC 6244: An Architecture for Network Management Using NETCONF and YANG](https://www.rfc-editor.org/rfc/rfc6244.html), Juniper Networks, June 2011: §1 "Origins of NETCONF and YANG", the NETCONF working group formed on the workshop's directions (Introduction)
- R. Enns, Ed., [RFC 4741: NETCONF Configuration Protocol](https://www.rfc-editor.org/rfc/rfc4741.html), Juniper Networks, December 2006: the first NETCONF specification (Introduction)
- [Nokia SR Linux 25.10, NETCONF](https://documentation.nokia.com/srlinux/25-10/books/system-mgmt/netconf.html): the server configuration, shared candidate, datastores, supported operations, XML only, no XPath filters, no notifications, roles (Concepts, Security lens)
- [ncclient manager API](https://ncclient.readthedocs.io/en/latest/manager.html): `get_config`, `edit_config`, `commit`, `locked`, `server_capabilities` (Parts 1–3)
- [lxml, ElementTree API](https://lxml.de/tutorial.html): `find`, `findtext` and namespaces (Part 2)
- [RFC 7950: The YANG 1.1 Data Modeling Language](https://www.rfc-editor.org/rfc/rfc7950.html): YANG as a language to model configuration data, state data, remote procedure calls and notifications; §4.2.2.1 a leaf "contains simple data like an integer or a string" (Before you start, Part 3).
