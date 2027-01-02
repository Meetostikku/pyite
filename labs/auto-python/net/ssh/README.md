# Netmiko: SSH to the routers, JSON back

## Introduction

**What this lab is about.** A script that reads the router list knows what the routers *should* look
like. To say what they look like *now*, it has to log in, the way an engineer does: open Secure Shell
(SSH) to the router, type a show command and read the answer. Netmiko is a Python library that holds
that conversation with a network device for you. And because text laid out for people breaks a script
when the layout changes, this lab asks the router for its answer as JavaScript Object Notation (JSON)
instead.

**The story so far.** `py-primer` tells how network automation began by scripting the command line,
and why operators asked for data a program can read. This lab's own story is the login it scripts.

**Where SSH came from.** Tatu Ylönen first published SSH on the Internet in July 1995, and his 1996 paper describes it as a replacement for rsh, rlogin, rcp, rdist and telnet ([Ylönen, "SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.ps)).

The second version of the protocol, SSH-2, was published as standards-track Requests for Comments (RFCs) in January 2006. Its architecture document, RFC 4251, is by T. Ylonen of SSH Communications Security Corp, with C. Lonvick of Cisco Systems as editor ([RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html)).

**Where Netmiko came from.** Netmiko is Kirk Byers's project; his name is on its license (linked in the Reference).

**Where this lab fits.** This is the second lab of the "Python for network automation" series in the
`auto-python` module. It builds on `py-net-basics` and its `routers.json`, and is the first lab that
touches a router. `py-net-api` comes next and asks srl1 the same kind of question through an application
programming interface (API) built for programs; `py-net-scale` runs this lab's check on every router at once.

## Before you start

- `py-net-basics`: running a script, JavaScript Object Notation (JSON), lists and dictionaries, `json.load()`, `for`, `if` and functions.
- `hardening-ssh-keys` is useful background on Secure Shell (SSH) keys and `known_hosts`, but this lab explains what it uses.

The lab reads the state of Border Gateway Protocol (BGP) sessions. All you need to know is that two neighboring routers keep a connection, a session, between them, and that the state Established means it is up.

## Scenario

Your `report.py` from the last lab knows what the routers *should* look like. It can't say what they look like *now*: that needs a login. An engineer would open SSH to each router and type `show bgp summary`. In this lab Python does the same with Netmiko, a library that drives SSH sessions to network devices, and then compares what it reads with `routers.json`.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Linux with Python 3.13 and Netmiko 4.5 | the controller | `eth1` `192.168.0.10/24` |
| `r1` | FRRouting (FRR) 10.4, autonomous system (AS) 65001 | router; SSH on its management port | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, AS65002 | router; SSH on its management port | `eth1` `192.168.0.2/24` |
| `srl1` | Nokia SR Linux 25.10, AS65003 | router (next lab) | `e1-1` `192.168.0.3/24` |

The three routers run the Border Gateway Protocol (BGP) in a triangle: `r1–r2` `10.0.1.0/31`, `r2–srl1` `10.0.2.0/31`, `r1–srl1` `10.0.3.0/31`. On r1 and r2 the account `netops` may log in over SSH and run `vtysh`, FRR's command shell. Its test password is in `/root/py/secrets.json`, so no script has to contain it.

## Concepts for this lab

### SSH, the way an engineer logs in

Secure Shell (SSH) gives you an encrypted terminal on another machine over Transmission Control Protocol (TCP) port 22 (Request for Comments (RFC) 4251 and 4253). The client and the server first agree on encryption and the server proves who it is with its **host key**; then you log in, here with a password, and get a shell. Everything you type goes to the router, and everything it prints comes back.

SSH exists because the tools before it, such as telnet and rlogin, sent everything in the clear.

The host key answers a simple worry: how do you know the machine answering on port 22 is really r1? RFC 4251 offers two ways. Either the client keeps a local database of host names and their keys, the known-hosts file, or a trusted Certification Authority (CA) certifies the server's key. If the client accepts a key it has never seen without checking, the connection still protects against passive listening, "however, it becomes vulnerable to active man-in-the-middle attacks" ([RFC 4251 §4.1](https://www.rfc-editor.org/rfc/rfc4251.html#section-4.1)).

So why does the protocol allow that unchecked first connection at all? The same section gives the trade-off. Implementations should not normally allow it by default, but with no widely deployed key infrastructure on the Internet in 2006, the option made the protocol much more usable while still giving a much higher level of security than telnet and rlogin. As one possible strategy it suggests a middle way: accept a key unchecked the first time, save it, and compare against it on every later connection. That first, unchecked connection is the gap the Security lens comes back to.

A script can open the same session. The hard part is not SSH itself but the conversation on top of it: wait for the router's prompt, send a command, read until the prompt comes back, and know that the output is complete.

### Netmiko: SSH for network devices

Netmiko is a Python library built on Paramiko (an SSH implementation in Python) that handles that conversation for many kinds of device. You tell it the `device_type`, and it knows the device's prompt and how to turn off paging (the `--More--` stops a router puts in long output). Its main calls (Netmiko docs):

| Call | What it does |
|---|---|
| `ConnectHandler(device_type=…, host=…, username=…, password=…)` | opens the SSH session, logs in and waits for the prompt; returns a connection object |
| `conn.send_command(cmd)` | sends one command and returns everything it printed, as one string, once the prompt is back |
| `conn.disconnect()` | closes the session |

Netmiko's README states the problem it was built for: network automation to screen-scraping devices is mostly about collecting show-command output and making configuration changes, and Netmiko aims to do both across a very broad set of platforms while "abstracting away low-level state control" ([Netmiko, "Why Netmiko?"](https://github.com/ktbyers/netmiko)). In other words, the low-level pattern matching is meant to become the library's job, so your script holds the commands.

An FRR router is a Linux machine, so its `device_type` is `linux`: Netmiko logs in to the Linux shell, and the command you send is `vtysh -c "…"`, which runs one FRR command and exits. SR Linux has its own type, `nokia_srl`, which you use in `py-net-scale`.

### Text for people, JSON for programs

`show bgp summary` prints a table laid out for a person to read. A script that reads it has to cut it into columns, by position or by spaces, and that breaks whenever the layout changes: a longer description, a new column in the next FRR release, an `Idle (Admin)` state that holds a space. Reading text output like this is called **screen-scraping**.

Operators said as much at an Internet Architecture Board workshop back in 2002: using command line interfaces as a programmatic interface "is troublesome because of parsing complexities" ([RFC 3535 §2.4](https://www.rfc-editor.org/rfc/rfc3535.html)).

FRR can print most `show` commands as JSON instead, with `json` at the end (FRR docs, "BGP"). The JSON has named fields, so a script asks for `"state"` by name and doesn't care where it sits on the screen. `json.loads()` turns a JSON *string* into Python values, as `json.load()` did for a file in the last lab (the `s` is for string).

## Part 1 — A first SSH session from Python

### The idea

The first step is the same one an engineer takes: log in and run one harmless command. If that works, the address, the account, the password and the shell are all right, and everything after it is only a different command.

```show
title: SSH from ctl to r1
text: "Run python3 version.py while this card is live: each dot is an SSH packet on ctl's management port."
live:
  link: ctl:eth1
  filter: SSH
```

```show
title: "What ConnectHandler and send_command do"
text: "One run of version.py, message by message: the SSH handshake, the login, one command and the logout. The times are milliseconds since the script started."
simplifies: "Paramiko's debug log and Netmiko's session log of one run, cut to the stages; the TCP handshake before the version strings isn't logged, and the key exchange's several packets are one message. Everything after the key exchange is encrypted."
scene:
  type: ladder
  parties: [{ctl: "ctl · Netmiko 4.5.0"}, {r1: "r1 · OpenSSH 9.7"}]
  from: "py-net-ssh, version.py with Paramiko debug log and Netmiko session_log on ctl"
simulate:
  - caption: "ConnectHandler opens TCP port 22 on 192.168.0.1. Each side first sends a line naming its SSH version and software: Paramiko 3.5.1 on ctl, OpenSSH 9.7 on r1."
    send:
      - {from: ctl, to: r1, label: "SSH-2.0-paramiko_3.5.1", time: "90 ms"}
      - {from: r1, to: ctl, label: "SSH-2.0-OpenSSH_9.7", time: "107 ms"}
  - caption: "The key exchange: the two agree on how to make a shared secret, which cipher to use, and r1 proves who it is with its ed25519 host key. From here on everything is encrypted."
    send:
      - from: ctl
        to: r1
        label: "key exchange, then new keys"
        time: "109 ms"
        pdu: {proto: SSH key exchange, Kex: curve25519-sha256, Host key: ssh-ed25519, Cipher: aes128-ctr, MAC: hmac-sha2-256}
        tag: [Kex, Host key]
      - {from: r1, to: ctl, label: "host key + new keys", time: "116 ms"}
  - caption: "ctl logs in as netops with the password from secrets.json, and r1 accepts it."
    send:
      - {from: ctl, to: r1, label: "login: netops, password", time: "156 ms"}
      - {from: r1, to: ctl, label: "Authentication successful", time: "163 ms"}
  - caption: "Netmiko opens a channel and asks for a shell. It presses Enter and reads what comes back, the prompt r1:~$: that is how it will know when a command has finished."
    send:
      - {from: ctl, to: r1, label: "open channel 0, start a shell", time: "207 ms"}
      - {from: r1, to: ctl, label: "prompt r1:~$", time: "471 ms"}
    mark: {ctl: "prompt is r1:~$"}
  - caption: "send_command types the command and Enter, then reads everything r1 prints until the prompt comes back."
    send:
      - {from: ctl, to: r1, label: "vtysh -c \"show version\""}
      - {from: r1, to: ctl, label: "FRRouting 10.4.1_git (r1) … r1:~$", time: "595 ms"}
  - caption: "disconnect() types exit and closes the session. The output is now an ordinary Python string on ctl, and the script prints its first line."
    send: [{from: ctl, to: r1, label: "exit, close", time: "617 ms"}]
    mark: {ctl: "prints FRRouting 10.4.1"}
```

**Predict.** `send_command` returns all of `show version`'s output as one string. How do you get just its first line?

**Task 1.** Write `/root/py/ssh/version.py`, which logs in to r1 and prints the first line of FRR's version, and run it:

```bash on:ctl
cd /root/py/ssh
cat > version.py <<'EOF'
# version.py: log in to r1 over SSH and print the first line of FRR's version
import json
from netmiko import ConnectHandler

with open("/root/py/secrets.json") as f:
    secrets = json.load(f)

conn = ConnectHandler(
    device_type="linux",
    host="192.168.0.1",
    username=secrets["frr"]["username"],
    password=secrets["frr"]["password"],
)
output = conn.send_command('vtysh -c "show version"')
conn.disconnect()
print(output.splitlines()[0])
EOF
python3 version.py
```

| Line | What it does |
|---|---|
| `from netmiko import ConnectHandler` | loads only `ConnectHandler` from the `netmiko` package, so the script can call it by that short name |
| `ConnectHandler(device_type=…, …)` | **keyword arguments**: each value is passed by name, so their order doesn't matter. The call returns once r1's prompt is there |
| `'vtysh -c "show version"'` | the command, in single quotes because it holds double quotes; on r1 it runs vtysh for one command |
| `output.splitlines()[0]` | `splitlines()` cuts the string into a list of lines; `[0]` is the first |

### What happened

```text
FRRouting 10.4.1_git (r1) on Linux(6.8.0-151-generic).
```

One line, from a router, without typing a password. Netmiko opened the session, recognized the Linux prompt, ran the command and read until the prompt came back, so `output` held the whole of `show version`. `splitlines()[0]` answered the Predict. The kernel version in brackets is the virtual machine's, since FRR runs in a container on it.

If it fails, the traceback's last line names the stage. `NetmikoAuthenticationException` means the login was refused; `NetmikoTimeoutException` means nothing answered on port 22. Those are the two errors you will see most from Netmiko.

```quiz
question: "version.py worked against r1. What must change to run it against r2?"
choices:
  - text: "Only host, to 192.168.0.2: the account, the password and the device type are the same"
    correct: true
    why: "r2 is the same kind of router with the same netops account, so only its address differs. That's why the next task loops over a list of addresses."
  - text: "The device_type, because r2 is a different router"
    why: "device_type describes the kind of device (its shell and prompt), and r2 runs the same FRR on Linux as r1."
  - text: "Nothing: Netmiko finds every router on the LAN by itself"
    why: "Netmiko connects only where you tell it to; finding devices is the inventory's job."
```

## Part 2 — Screen text breaks, JSON doesn't

### The idea

Now read something that changes: the BGP sessions. A person reads `show bgp summary` easily. A script would have to guess where the state column is. Ask FRR for JSON and the guessing stops.

Here is the text r1 prints, run from **Tests** → *BGP on r1* or on r1:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65002         8         7        3    0    0 00:01:04            2        3 r2
10.0.3.1        4      65003         7         7        3    0    0 00:00:31            2        3 srl1
```

The column `State/PfxRcd` holds the number of prefixes received when the session is up, and the state name otherwise. So "is the session up?" means "is that column a number?". That works until a state like `Idle (Admin)` adds a space and shifts every column after it. This is screen-scraping, and it breaks quietly.

The same command with `json` gives named fields (trimmed to one peer):

```text
{
"ipv4Unicast":{
  "routerId":"10.255.0.1",
  "as":65001,
  "peers":{
    "10.0.1.1":{
      "hostname":"r2",
      "remoteAs":65002,
      "peerUptime":"00:01:12",
      "pfxRcd":2,
      "pfxSnt":3,
      "state":"Established",
      "desc":"r2"
    },
```

| Field | Means |
|---|---|
| `peers` | a dictionary keyed by the peer's address: one entry per BGP neighbor |
| `remoteAs` | the neighbor's autonomous system (AS) number |
| `state` | the BGP finite state machine's state; `Established` means the session is up (RFC 4271 §8) |
| `pfxRcd`, `pfxSnt` | prefixes received from and sent to that peer |
| `desc` | the neighbor's `description` from r1's configuration |

```show
title: "From r1's JSON to one line per session"
text: "r1's reply after json.loads(): each field has a name, so the loop asks for state by name instead of by column."
simplifies: "Only the fields peers.py prints are in the tree; the real reply has about 20 per peer. r2's reply has the same shape and is not drawn."
scene:
  - type: tree
    nodes:
      - {id: summary, label: "summary (dict)"}
      - {id: v4, parent: summary, label: "\"ipv4Unicast\""}
      - {id: rid, parent: v4, label: "\"routerId\": 10.255.0.1"}
      - {id: as, parent: v4, label: "\"as\": 65001"}
      - {id: peers, parent: v4, label: "\"peers\": one per address"}
      - {id: p1, parent: peers, label: "\"10.0.1.1\""}
      - {id: p1desc, parent: p1, label: "\"desc\": \"r2\""}
      - {id: p1state, parent: p1, label: "\"state\": \"Established\""}
      - {id: p1pfx, parent: p1, label: "\"pfxRcd\": 2"}
      - {id: p3, parent: peers, label: "\"10.0.3.1\""}
      - {id: p3desc, parent: p3, label: "\"desc\": \"srl1\""}
      - {id: p3state, parent: p3, label: "\"state\": \"Established\""}
      - {id: p3pfx, parent: p3, label: "\"pfxRcd\": 2"}
  - {type: terminal, host: "root@ctl: /root/py/ssh", prompt: "#", from: "py-net-ssh, Netmiko and FRR 10.4 show bgp summary json"}
simulate:
  - caption: "send_command gave back r1's answer as one long string. json.loads() turns it into dictionaries: peers is keyed by each neighbor's address."
    mark: {summary: {text: dict, tone: info}, peers: {text: "2 keys", tone: info}}
  - caption: ".items() gives each key with its value. First pass: peer is \"10.0.1.1\" and info is r2's dictionary, printed as one line."
    run:
      cmd: python3 peers.py
      out: r1 10.0.1.1 r2 Established 2
      hl: {Established: ok}
    mark: {p1: {text: peer, tone: info}, p1desc: info, p1state: ok, p1pfx: info}
  - caption: "Second pass: 10.0.3.1 and srl1's details. A third neighbor would simply be a third pass through the loop."
    run:
      out: r1 10.0.3.1 srl1 Established 2
      hl: {Established: ok}
    mark: {p1: null, p1desc: null, p1state: null, p1pfx: null, p3: {text: peer, tone: info}, p3desc: info, p3state: ok, p3pfx: info}
  - caption: "The outer loop logs in to r2 and walks its reply the same way. Four sessions, all Established, 2 prefixes each: the other two routers' loopbacks."
    run:
      out: |
        r2 10.0.1.0 r1 Established 2
        r2 10.0.2.1 srl1 Established 2
      hl: {"r2 10.0.2.1 srl1 Established 2": ok}
    mark: {p3: null, p3desc: null, p3state: null, p3pfx: null}
```

**Predict.** `peers` is a dictionary, not a list. What does `for peer, info in peers.items():` give `peer` and `info` on each pass?

**Task 2.** Write `/root/py/ssh/peers.py`, which reads the sessions of both r1 and r2 as JSON and prints one line per session:

```bash on:ctl
cd /root/py/ssh
cat > peers.py <<'EOF'
# peers.py: read the BGP sessions of r1 and r2 as JSON and print one line per session
import json
from netmiko import ConnectHandler

with open("/root/py/secrets.json") as f:
    secrets = json.load(f)

for name, address in [("r1", "192.168.0.1"), ("r2", "192.168.0.2")]:
    with ConnectHandler(device_type="linux", host=address,
                        username=secrets["frr"]["username"],
                        password=secrets["frr"]["password"]) as conn:
        text = conn.send_command('vtysh -c "show bgp summary json"')
    summary = json.loads(text)
    for peer, info in summary["ipv4Unicast"]["peers"].items():
        print(name, peer, info["desc"], info["state"], info["pfxRcd"])
EOF
python3 peers.py
```

| Line | What it does |
|---|---|
| `for name, address in [("r1", …), ("r2", …)]:` | a list of **tuples**, fixed pairs of values; each pass unpacks one pair into two names |
| `with ConnectHandler(…) as conn:` | the connection as a `with` block: it is closed when the block ends, even after an error, so no `disconnect()` is needed |
| `json.loads(text)` | the JSON string becomes a dictionary |
| `….items()` | each key and its value, as pairs: the peer's address and its details |

### What happened

```text
r1 10.0.1.1 r2 Established 2
r1 10.0.3.1 srl1 Established 2
r2 10.0.1.0 r1 Established 2
r2 10.0.2.1 srl1 Established 2
```

Four sessions, two per router, all `Established`, each with 2 prefixes received: the two other routers' loopbacks. The script never looked at a column position: it asked for `state` by name. A new FRR release can reorder its text table or add a column, and this script keeps working.

The Predict: `.items()` hands over each key and its value together, so `peer` is the address string and `info` is that peer's dictionary. Looping over the dictionary itself would give only the keys.

<details class="deeper"><summary>Going deeper: TextFSM, when a device has no JSON</summary>

Some devices only print text. Netmiko can pass such output through a TextFSM template, a file of regular expressions per command, with `send_command(cmd, use_textfsm=True)`; the ntc-templates collection has templates for many vendors' commands. It is still screen-scraping, only shared and tested by many people. Prefer JSON, or an application programming interface (API, next lab), wherever the device offers it.

Here is what such a template looks like, written for the two text lines of `show bgp summary` above. Read
it as a sketch of the idea; this lab never runs it.

```text
Value NEIGHBOR (\S+)
Value AS (\d+)
Value STATE_PFXRCD (\S+)

Start
  ^${NEIGHBOR}\s+4\s+${AS}\s+(?:\d+\s+){5}\S+\s+${STATE_PFXRCD} -> Record
```

- `Value NAME (regex)`: one field to capture, with the regular expression it must match, in parentheses.
  The `Value` lines come first. A `Value` can also take options such as `Required` (a row is kept only if
  this field matched) or `Filldown` (keep the last value for the rows that follow).
- A blank line, then `Start`: the state the parser begins in. The TextFSM documentation calls this label
  mandatory; a template without it won't parse.
- Each rule under a state starts with one or two spaces and `^`, and is matched against one line of text.
  `${NEIGHBOR}` drops that field's regular expression into the rule.
- `-> Record`: when the rule matches, save the fields collected so far as one row.

The result is a table: a header of the field names, then one row per peer line. And the weakness hasn't
gone away, it has moved into the template. `\S+` stops at the first space, so for a peer in `Idle (Admin)`
this template captures `Idle` and drops `(Admin)`. Someone has to notice and fix the template, for every
command and every software release that changes the text.

Template Text Parser (TTP) takes the opposite approach: its template is the text itself, with `{{ name }}`
placeholders where the values go, for example `interface {{ interface }}` on one line and
` ip address {{ ip }}/{{ mask }}` on the next. Its results come back as named fields, ready for JSON. Both
tools are worth knowing for devices that only print text; neither is needed in this course, where FRR and
SR Linux both answer in JSON.

</details>

```quiz
question: "FRR's next release adds a column to the text of show bgp summary. Which script breaks?"
choices:
  - text: "One that cuts the text table into columns by position; peers.py, which reads JSON fields by name, keeps working"
    correct: true
    why: "JSON fields have names, so an added field doesn't move the ones you read."
  - text: "Both, because both read the same command's output"
    why: "They read different outputs: the text table and the JSON document are two separate formats of the same data."
  - text: "Neither, because Netmiko adjusts to the new layout"
    why: "Netmiko only returns what the router printed; it doesn't interpret the output."
```

## Part 3 — Compare what is with what should be

### The idea

Reading state is half the job. Automation becomes useful when the script knows what *should* be there and says when reality differs. `routers.json` already lists each router's expected peers. A check script reads both, compares, and gives an **exit status**: 0 when everything matches, 1 when it doesn't. Other tools (a scheduled job, a pipeline) read the status, not the text.

`sys.exit(1)` ends a script with status 1 (Python docs, `sys.exit`). A script that reaches its end without it exits 0.

```mermaid
flowchart TD
  A[routers.json: expected peers] --> C{each expected peer<br/>Established?}
  B[r1, r2: show bgp summary json] --> C
  C -- yes --> D[count it]
  C -- no --> E[print FAIL, count a problem]
  D --> F{problems?}
  E --> F
  F -- none --> G[exit 0]
  F -- some --> H[exit 1]
```

```show
title: "What should be, against what is"
text: "bgp_check.py lays routers.json's expected peers beside the peers each FRR router reports as Established."
simplifies: "srl1 and r4 are skipped by the script (not FRR, not installed) and left out. The What if run's output is trimmed to the lines the text gives."
scene:
  - {type: terminal, host: "root@ctl: /root/py/ssh", prompt: "#", from: "py-net-ssh, bgp_check.py with Netmiko against FRR 10.4"}
  - type: table
tables:
  "expected against Established":
    columns: [check, "should be (routers.json)", "is (router's JSON)"]
    rows:
      - ["r1 → r2", expected, "?"]
      - ["r1 → srl1", expected, "?"]
      - ["r2 → r1", expected, "?"]
      - ["r2 → srl1", expected, "?"]
simulate:
  - caption: "routers.json says what should be: r1 and r2 are FRR and installed, and each should have a session to both other routers."
  - caption: "The script logs in to r1 and keeps the desc of every peer whose state is Established: r2 and srl1. Both expected names are in that list."
    run:
      cmd: python3 bgp_check.py; echo "exit $?"
      out: "r1: 2 of 2 expected sessions Established"
      hl: {"2 of 2": ok}
    tables: {"expected against Established": {set: [["r1 → r2", expected, Established], ["r1 → srl1", expected, Established]]}}
    mark: {"expected against Established": {"r1 → r2": ok, "r1 → srl1": ok}}
  - caption: "r2 matches too. Nothing is missing, so problems stays 0 and the script ends with exit status 0: the signal a scheduled job reads."
    run:
      out: |
        r2: 2 of 2 expected sessions Established
        all expected sessions are Established
        exit 0
      hl: {"exit 0": ok}
    tables: {"expected against Established": {set: [["r2 → r1", expected, Established], ["r2 → srl1", expected, Established]]}}
    mark: {"expected against Established": {"r2 → r1": ok, "r2 → srl1": ok}}
  - caption: "What if: on r2, neighbor 10.0.2.1 shutdown stops the session to srl1. The same check now finds srl1 missing from r2's list, prints FAIL and exits 1."
    run:
      cmd: python3 bgp_check.py; echo "exit $?"
      out: |
        FAIL r2: session to srl1 is not Established
        r2: 1 of 2 expected sessions Established
        exit 1
      hl: {"FAIL r2: session to srl1 is not Established": bad, "exit 1": bad}
    tables: {"expected against Established": {set: [["r2 → srl1", expected, "not Established"]]}}
    mark: {"expected against Established": {"r2 → srl1": bad}}
  - caption: "no neighbor 10.0.2.1 shutdown on r2 brings it back. Within a few seconds the session is Established again, and the check exits 0."
    tables: {"expected against Established": {set: [["r2 → srl1", expected, Established]]}}
    mark: {"expected against Established": {"r2 → srl1": ok}}
```

**Predict.** routers.json lists r1's peers by name (`r2`, `srl1`); FRR's JSON is keyed by address. Which field lets the script match the two?

**Task 3.** Write `/root/py/ssh/bgp_check.py`, run it, and print its exit status:

```bash on:ctl
cd /root/py/ssh
cat > bgp_check.py <<'EOF'
# bgp_check.py: compare every FRR router's BGP sessions with routers.json; exit 1 if any is not Established
import json
import sys
from netmiko import ConnectHandler

with open("/root/py/secrets.json") as f:
    secrets = json.load(f)
with open("/root/py/routers.json") as f:
    routers = json.load(f)["routers"]


def sessions(address):
    """Log in to one FRR router and return its BGP peers: {peer address: details}."""
    with ConnectHandler(device_type="linux", host=address,
                        username=secrets["frr"]["username"],
                        password=secrets["frr"]["password"]) as conn:
        text = conn.send_command('vtysh -c "show bgp summary json"')
    return json.loads(text)["ipv4Unicast"]["peers"]


problems = 0
for router in routers:
    if router["platform"] != "frr" or router["status"] != "installed":
        continue
    peers = sessions(router["mgmt_ip"])
    up = [info["desc"] for info in peers.values() if info["state"] == "Established"]
    for expected in router["peers"]:
        if expected not in up:
            print(f"FAIL {router['name']}: session to {expected} is not Established")
            problems += 1
    print(f"{router['name']}: {len(up)} of {len(router['peers'])} expected sessions Established")

if problems:
    sys.exit(1)
print("all expected sessions are Established")
EOF
python3 bgp_check.py; echo "exit $?"
```

| Line | What it does |
|---|---|
| `if … or …: continue` | `continue` skips to the next router: srl1 (not FRR) and r4 (not installed) are left out |
| `up = [info["desc"] for info in peers.values() if …]` | a **list comprehension**: a list built in one line, here the descriptions of the peers that are Established |
| `if expected not in up:` | `in` tests whether a value is in a list; `not in` is its opposite |
| `problems += 1` | short for `problems = problems + 1` |
| `if problems:` | a number counts as true when it is not 0 |

### What happened

```text
r1: 2 of 2 expected sessions Established
r2: 2 of 2 expected sessions Established
all expected sessions are Established
exit 0
```

The script matched names with `desc`, the neighbor description in each router's FRR configuration: that answers the Predict, and it means the check is only as good as those descriptions. A typo in a description would read as a missing session.

**What if.** Break a session on purpose and watch the check notice. On r2, shut the session to srl1, run the check, then bring it back:

```on:r2
configure terminal
router bgp 65002
 neighbor 10.0.2.1 shutdown
end
```

Run `python3 bgp_check.py; echo "exit $?"` on ctl: it prints `FAIL r2: session to srl1 is not Established`, `r2: 1 of 2 expected sessions Established` and `exit 1`. Then undo it on r2:

```on:r2
configure terminal
router bgp 65002
 no neighbor 10.0.2.1 shutdown
end
```

Within a few seconds the session is Established again, and the check exits 0.

```quiz
question: "bgp_check.py prints FAIL but a scheduled job that runs it reports success. What is the most likely mistake?"
choices:
  - text: "The script printed FAIL but still exited 0, because the sys.exit(1) was missing or never reached"
    correct: true
    why: "Jobs and pipelines judge a program by its exit status; text on the screen means nothing to them."
  - text: "The job should have searched the output for the word FAIL"
    why: "That is screen-scraping again: fragile. The exit status is the contract between programs."
  - text: "The router was down, so nothing ran"
    why: "Then Netmiko would have raised an exception, and an uncaught exception exits 1, not 0."
```

## Summary

- SSH gives an encrypted terminal on another machine. The host key proves which machine answered, and a client that accepts an unknown key without checking is open to a man-in-the-middle attack.
- Netmiko handles the conversation on top of SSH: it waits for the prompt, sends a command and returns everything the command printed as one string.
- Text laid out for people breaks a script when a column moves or a value gains a space. JSON has named fields, so a script asks for the state by name.
- You logged in to a router from Python and printed one line of its version, with the password read from a file and not written in the script.
- You read every BGP session of two routers as JSON, turned the text into dictionaries and printed one line per session.
- You compared the live sessions with the list of what should be there, and saw the check fail when you shut one session down.
- A check script's exit status is what other tools read: 0 when everything matches, 1 when it doesn't.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Host key | the key an SSH server uses to prove who it is | SSH, the way an engineer logs in |
| Known-hosts file | the client's own database of host names and their keys | SSH, the way an engineer logs in |
| Netmiko | a Python library that drives SSH sessions to many kinds of network device | Netmiko: SSH for network devices |
| Device type | the setting that tells Netmiko what kind of device it is talking to | Netmiko: SSH for network devices |
| Screen-scraping | reading values out of text that was laid out for a person | Text for people, JSON for programs |
| Keyword argument | a value passed to a function by name, so the order doesn't matter | Part 1 — A first SSH session from Python |
| Established | the BGP state that means the session is up | Part 2 — Screen text breaks, JSON doesn't |
| Tuple | a fixed group of values, here a pair | Part 2 — Screen text breaks, JSON doesn't |
| Exit status | the number a script ends with, which other tools read | Part 3 — Compare what is with what should be |
| List comprehension | a list built in one line | Part 3 — Compare what is with what should be |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check py-net-ssh
```

## Security lens

- The routers accept a password for `netops`, and anyone who reads `secrets.json` has it. Key logins (`use_keys=True, key_file=…` in Netmiko) and a vault for secrets are what real teams use; the next lab's API login has the same problem.
- Netmiko accepts any host key the first time by default, so a machine pretending to be r1 would get the password. `ssh-keyscan` the routers' keys once and load them as known hosts to close that gap.
- `netops` can run every `vtysh` command, including `configure terminal`. A read-only check needs only `show`: limit what the account may do, so a buggy script can't change the network.
- In this lab r1's and r2's sshd log nowhere, as no syslog daemon runs on them. On a real router, send sshd's log to syslog: a burst of logins from ctl at 3 a.m. is your script, a login from anywhere else is worth a look.

## Further consideration

1. `peers.py` logs in to r1, then to r2, one after the other. With 300 routers at two seconds each, how long does it take, and what would you change? (The `py-net-scale` lab answers one way.)
2. The check trusts the `desc` field to name the peer. What would be a sturdier way to match routers.json to FRR's sessions?

## Reference

- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html) and [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253.html): SSH architecture, host keys and the transport (Concepts)
- T. Ylonen and C. Lonvick, Ed., [RFC 4251: The Secure Shell (SSH) Protocol Architecture](https://www.rfc-editor.org/rfc/rfc4251.html), SSH Communications Security Corp and Cisco Systems, January 2006 (Introduction), further: §4.1 the two host-key trust models, the unchecked first connection, why the protocol allows it, and the save-and-compare strategy (Concepts)
- [Ylönen, "SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.ps): SSH first published July 1995; intended as a replacement for rsh, rlogin, rcp, rdist and telnet (Introduction)
- J. Schoenwaelder, [RFC 3535: Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003, §2.4: the CLI as a programmatic interface and its parsing complexities (Concepts)
- [Netmiko README, "Why Netmiko?"](https://github.com/ktbyers/netmiko): the problem Netmiko was built for (Concepts); and its [LICENSE](https://github.com/ktbyers/netmiko/blob/develop/LICENSE), copyright 2016 Kirk Byers (Introduction)
- [RFC 4271 §8](https://www.rfc-editor.org/rfc/rfc4271.html#section-8): the BGP finite state machine and the Established state (Part 2)
- [Netmiko](https://github.com/ktbyers/netmiko): `ConnectHandler`, `send_command`, the `with` form (Parts 1–3)
- [TextFSM wiki](https://github.com/google/textfsm/wiki/TextFSM): `Value` lines and options, the mandatory `Start` state, rules and `Record` (Part 2, Going deeper)
- [TTP documentation](https://ttp.readthedocs.io/en/latest/): templates with `{{ name }}` placeholders (Part 2, Going deeper)
- [Netmiko supported platforms](https://ktbyers.github.io/netmiko/PLATFORMS.html): `linux` and `nokia_srl` device types (Concepts)
- [Netmiko API documentation](https://ktbyers.github.io/netmiko/docs/netmiko/index.html): `send_command` waits for the prompt, `read_timeout`, `conn_timeout` (Part 1)
- [FRR documentation, BGP](https://docs.frrouting.org/en/latest/bgp.html): `show bgp summary [json]` (Part 2)
- [Python `json.loads()`](https://docs.python.org/3/library/json.html#json.loads): a JSON string to Python values (Part 2)
- [Python tutorial, Data Structures](https://docs.python.org/3/tutorial/datastructures.html): tuples, list comprehensions, looping over `items()` (Parts 2–3)
- [Python `sys.exit()`](https://docs.python.org/3/library/sys.html#sys.exit): the exit status (Part 3)
