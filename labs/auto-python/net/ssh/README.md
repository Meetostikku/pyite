# Netmiko: SSH to the routers, JSON back

## Before you start

- `py-net-basics`: running a script, JavaScript Object Notation (JSON), lists and dictionaries, `json.load()`, `for`, `if` and functions.
- `bash-ssh` is useful background on Secure Shell (SSH), but this lab explains what it uses.

## Scenario

Your `report.py` from the last lab knows what the routers *should* look like. It can't say what they look like *now*: that needs a login. An engineer would open SSH to each router and type `show bgp summary`. In this lab Python does the same with Netmiko, a library that drives SSH sessions to network devices, and then compares what it reads with `routers.json`.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Linux with Python 3.13 and Netmiko 4.5 | the controller | `eth1` `192.168.0.10/24` |
| `r1` | FRRouting (FRR) 10.4, AS65001 | router; SSH on its management port | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, AS65002 | router; SSH on its management port | `eth1` `192.168.0.2/24` |
| `srl1` | Nokia SR Linux 25.10, AS65003 | router (next lab) | `e1-1` `192.168.0.3/24` |

The three routers run the Border Gateway Protocol (BGP) in a triangle: `r1–r2` `10.0.1.0/31`, `r2–srl1` `10.0.2.0/31`, `r1–srl1` `10.0.3.0/31`. On r1 and r2 the account `netops` may log in over SSH and run `vtysh`, FRR's command shell. Its test password is in `/root/py/secrets.json`, so no script has to contain it.

## Concepts for this lab

### SSH, the way an engineer logs in

Secure Shell (SSH) gives you an encrypted terminal on another machine over Transmission Control Protocol (TCP) port 22 (Request for Comments (RFC) 4251 and 4253). The client and the server first agree on encryption and the server proves who it is with its **host key**; then you log in, here with a password, and get a shell. Everything you type goes to the router, and everything it prints comes back.

A script can open the same session. The hard part is not SSH itself but the conversation on top of it: wait for the router's prompt, send a command, read until the prompt comes back, and know that the output is complete.

### Netmiko: SSH for network devices

Netmiko is a Python library built on Paramiko (an SSH implementation in Python) that handles that conversation for many kinds of device. You tell it the `device_type`, and it knows the device's prompt and how to turn off paging (the `--More--` stops a router puts in long output). Its main calls (Netmiko docs):

| Call | What it does |
|---|---|
| `ConnectHandler(device_type=…, host=…, username=…, password=…)` | opens the SSH session, logs in and waits for the prompt; returns a connection object |
| `conn.send_command(cmd)` | sends one command and returns everything it printed, as one string, once the prompt is back |
| `conn.disconnect()` | closes the session |

An FRR router is a Linux machine, so its `device_type` is `linux`: Netmiko logs in to the Linux shell, and the command you send is `vtysh -c "…"`, which runs one FRR command and exits. SR Linux has its own type, `nokia_srl`, which you use in `py-net-scale`.

### Text for people, JSON for programs

`show bgp summary` prints a table laid out for a person to read. A script that reads it has to cut it into columns, by position or by spaces, and that breaks whenever the layout changes: a longer description, a new column in the next FRR release, an `Idle (Admin)` state that holds a space. Reading text output like this is called **screen scraping**.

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
text: Step through one Netmiko session to r1.
simplifies: "The SSH key exchange and the login take several packets each; the card draws each stage as one."
simulate:
  - caption: "ConnectHandler opens TCP port 22 on 192.168.0.1 and runs the SSH handshake: r1 proves who it is with its host key, and the two agree on encryption."
    send: [{path: [ctl, sw1, r1], label: "SSH handshake", color: "#1c7ed6"}]
  - caption: "ctl logs in as netops with the password from secrets.json. r1 starts netops's shell, and Netmiko waits until it sees the prompt."
    send: [{path: [ctl, sw1, r1], label: "login netops", color: "#1c7ed6"}, {path: [r1, sw1, ctl], label: "prompt r1:~$", color: "#2b8a3e", at: 0.9}]
  - caption: "send_command types the command and Enter, then reads everything r1 prints until the prompt appears again."
    send: [{path: [ctl, sw1, r1], label: "vtysh -c \"show version\"", color: "#e8590c"}, {path: [r1, sw1, ctl], label: "FRRouting 10.4.1 …", color: "#c2255c", at: 0.9}]
  - caption: "disconnect() closes the session; the text is now an ordinary Python string on ctl."
    send: [{path: [ctl, sw1, r1], label: "close", color: "#c92a2a"}]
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

One line, from a router, without typing a password. Netmiko opened the session, recognised the Linux prompt, ran the command and read until the prompt came back, so `output` held the whole of `show version`. `splitlines()[0]` answered the Predict. The kernel version in brackets is the virtual machine's, since FRR runs in a container on it.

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

The column `State/PfxRcd` holds the number of prefixes received when the session is up, and the state name otherwise. So "is the session up?" means "is that column a number?". That works until a state like `Idle (Admin)` adds a space and shifts every column after it. This is screen scraping, and it breaks quietly.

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
text: "Step through json.loads() and the loop over peers."
simplifies: "Only the fields the script prints are shown; the real reply has about 20 per peer."
stage:
  nodes:
    text: {at: [40, 130], icon: "📄", label: "JSON string"}
    loads: {at: [290, 130], icon: "⚙", label: "json.loads()"}
    out: {at: [540, 130], icon: "🖥", label: "print()"}
  links:
    - text-loads
    - loads-out
tables:
  "summary[\"ipv4Unicast\"][\"peers\"]":
    columns: [key, desc, state]
    rows: []
simulate:
  - caption: "send_command returned r1's JSON as one long string. json.loads() turns it into dictionaries."
    send: [{from: text, to: loads, label: "string", color: "#1c7ed6"}]
    tables: {"summary[\"ipv4Unicast\"][\"peers\"]": {set: [["10.0.1.1", r2, Established], ["10.0.3.1", srl1, Established]]}}
  - caption: ".items() gives each key with its value: first the address 10.0.1.1 and r2's details, printed as one line."
    send: [{from: loads, to: out, label: "r1 10.0.1.1 r2 …", color: "#2b8a3e"}]
  - caption: "Then 10.0.3.1 and srl1's details. A third neighbor would simply be a third pass through the loop."
    send: [{from: loads, to: out, label: "r1 10.0.3.1 srl1 …", color: "#2b8a3e"}]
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

Some devices only print text. Netmiko can pass such output through a TextFSM template, a file of regular expressions per command, with `send_command(cmd, use_textfsm=True)`; the ntc-templates collection has templates for many vendors' commands. It is still screen scraping, only shared and tested by many people. Prefer JSON, or an application programming interface (API, next lab), wherever the device offers it.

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
text: Step through bgp_check.py's comparison for r2.
simplifies: "The SSH session is drawn as one request and one reply; only r2 is shown, r1 is checked the same way."
tables:
  "r2: expected (routers.json)":
    columns: [peer, "Established?"]
    rows:
      - [r1, "?"]
      - [srl1, "?"]
simulate:
  - caption: "The script reads routers.json: r2 is FRR and installed, and should have sessions to r1 and srl1."
  - caption: "It logs in to r2 and asks for show bgp summary json."
    send: [{path: [ctl, sw1, r2], label: "show bgp summary json", color: "#e8590c"}, {path: [r2, sw1, ctl], label: "JSON: 2 peers", color: "#c2255c", at: 0.9}]
  - caption: "The list comprehension keeps the desc of every Established peer: r1 and srl1. Each expected name is looked up in that list."
    tables: {"r2: expected (routers.json)": {set: [[r1, "yes"], [srl1, "yes"]]}}
  - caption: "Nothing is missing, so problems stays 0 and the script exits 0. Had srl1 been missing, it would print FAIL and exit 1."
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
    why: "That is screen scraping again: fragile. The exit status is the contract between programs."
  - text: "The router was down, so nothing ran"
    why: "Then Netmiko would have raised an exception, and an uncaught exception exits 1, not 0."
```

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

- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251) and [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253): SSH architecture, host keys and the transport (Concepts)
- [RFC 4271 §8](https://www.rfc-editor.org/rfc/rfc4271#section-8): the BGP finite state machine and the Established state (Part 2)
- [Netmiko](https://github.com/ktbyers/netmiko): `ConnectHandler`, `send_command`, the `with` form (Parts 1–3)
- [Netmiko supported platforms](https://ktbyers.github.io/netmiko/PLATFORMS.html): `linux` and `nokia_srl` device types (Concepts)
- [Netmiko API documentation](https://ktbyers.github.io/netmiko/docs/netmiko/index.html): `send_command` waits for the prompt, `read_timeout`, `conn_timeout` (Part 1)
- [FRR documentation, BGP](https://docs.frrouting.org/en/latest/bgp.html): `show bgp summary [json]` (Part 2)
- [Python `json.loads()`](https://docs.python.org/3/library/json.html#json.loads): a JSON string to Python values (Part 2)
- [Python tutorial, Data Structures](https://docs.python.org/3/tutorial/datastructures.html): tuples, list comprehensions, looping over `items()` (Parts 2–3)
- [Python `sys.exit()`](https://docs.python.org/3/library/sys.html#sys.exit): the exit status (Part 3)
