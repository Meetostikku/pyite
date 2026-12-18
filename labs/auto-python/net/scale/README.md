# Nornir: one task on every router at once

## Before you start

- `py-net-ssh`: Netmiko sessions over Secure Shell (SSH) and FRR's JavaScript Object Notation (JSON) output.
- `py-net-api`: SR Linux's data names (`session-state`), exceptions, and why a timeout matters.

## Scenario

`bgp_check.py`, the Border Gateway Protocol (BGP) check from `py-net-ssh`, logs in to one router, then the next. That is fine for two routers and slow for two hundred, and its loop, logins and error handling were all your own code. Nornir is a Python framework that does that part for you: it keeps an **inventory** of hosts, runs one **task** on many of them at the same time, and collects each host's result, including the ones that failed. In this lab you describe the lab's routers to Nornir, read BGP state from all of them at once, and write a report that doesn't lose a host because another one failed.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Linux with Python 3.13, Nornir 3.6, nornir-netmiko | the controller | `eth1` `192.168.0.10/24` |
| `r1` | FRRouting (FRR) 10.4, AS65001 | router; SSH | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, AS65002 | router; SSH | `eth1` `192.168.0.2/24` |
| `srl1` | Nokia SR Linux 25.10, AS65003 | router; SSH | `e1-1` `192.168.0.3/24` |
| (r4) | planned, not installed | nothing answers | `192.168.0.4` |

The three routers run the Border Gateway Protocol (BGP) in a triangle. The Nornir project in `/root/py/scale` already has its settings, defaults and groups; its host list knows only r1.

## Concepts for this lab

### An inventory: hosts, groups and defaults

Nornir reads its inventory from three YAML (YAML Ain't Markup Language) files (Nornir tutorial, "Inventory"):

| File | Holds | In this lab |
|---|---|---|
| `hosts.yaml` | one entry per device: its `hostname` (the address to connect to), its `groups` and free `data` | r1, and you add the rest |
| `groups.yaml` | settings shared by a kind of device | `frr` (platform `linux`, user `netops`) and `srlinux` (platform `nokia_srl`, user `admin`) |
| `defaults.yaml` | what every host gets unless something else says otherwise | a 5-second connection timeout |

When Nornir needs a value for a host, it looks at the host first, then its groups, then the defaults, and takes the first it finds. So r2 needs only its address and its group: the platform and the user come from `frr`. `config.yaml` says where the three files are and which **runner** to use.

The **platform** is the name Netmiko knows the device by: the `device_type` you passed to `ConnectHandler` in `py-net-ssh`. Nornir hands it over for you.

### Tasks, runners and results

A **task** is a Python function that takes one argument, `task`, and does the work for one host: `task.host` is the host it runs for. `nr.run(task=f)` runs `f` once per host. The **threaded** runner runs up to `num_workers` hosts at the same time in **threads**, several lines of work in one Python process, so a host that is slow to answer doesn't hold up the others (Nornir docs, "Configuration").

A task can call other tasks with `task.run(…)`. The plugin `nornir_netmiko` provides `netmiko_send_command`, a task that opens a Netmiko connection to the host and sends one command; Nornir keeps the connection open for later tasks on the same host.

`nr.run()` returns an **aggregated result**: a dictionary of host name to that host's results. Each host's entry is a **multi-result**, a list with one result per task it ran: `[0]` is your task, `[1]` the `netmiko_send_command` inside it. Every result has `.result` (what the task returned), `.failed` and `.exception` (Nornir tutorial, "Processing results").

### A failed host doesn't stop the others

If a task raises an exception on one host, Nornir catches it, marks that host failed, and carries on with the rest (Nornir tutorial, "Failed Tasks"). The script then decides what a failure means. That is the difference from `bgp_check.py`, where one dead router would have stopped the loop with a traceback.

## Part 1 — Telling Nornir what exists

### The idea

A script that works on many routers needs the list somewhere other than in its code. `routers.json` was a list you read yourself; Nornir's inventory is the same idea in a format Nornir understands, with groups so that what is shared is written once.

```show
title: "Where r2's settings come from"
text: Step through how Nornir finds r2's address, platform and user.
simplifies: "Nornir looks values up when they are used; the card shows the three files side by side."
stage:
  nodes:
    host: {at: [40, 130], icon: "📄", label: "hosts.yaml: r2"}
    group: {at: [300, 40], icon: "📄", label: "groups.yaml: frr"}
    def: {at: [300, 220], icon: "📄", label: "defaults.yaml"}
    r2: {at: [560, 130], icon: "🖧", label: "r2 as Nornir sees it"}
  links:
    - host-group
    - host-def
    - host-r2
tables:
  "r2":
    columns: [setting, value, from]
    rows: []
simulate:
  - caption: "hostname is in r2's own entry: 192.168.0.2. So is its data, status installed."
    send: [{from: host, to: r2, label: "hostname, data", color: "#1c7ed6"}]
    tables: {"r2": {set: [[hostname, 192.168.0.2, hosts.yaml], [status, installed, hosts.yaml]]}}
  - caption: "r2's entry has no platform or username, so Nornir looks in its group, frr."
    send: [{from: group, to: host, label: "platform, username", color: "#2b8a3e"}]
    tables: {"r2": {set: [[platform, linux, "group frr"], [username, netops, "group frr"]]}}
  - caption: "The connection timeout is in neither, so it comes from the defaults: 5 seconds for every host."
    send: [{from: def, to: host, label: "conn_timeout 5", color: "#e8590c"}]
    tables: {"r2": {set: [[conn_timeout, "5", defaults.yaml]]}}
```

**Predict.** srl1 is in group `srlinux`. Which user will Nornir log in with, and where does that come from?

**Task 1.** Add r2, srl1 and r4 to `/root/py/scale/hosts.yaml`, each in its group and with its `status` from routers.json, then load the inventory:

```bash on:ctl
cd /root/py/scale
cat > hosts.yaml <<'EOF'
# every router Nornir works on: its address, its group, and data of our own
r1:
  hostname: 192.168.0.1
  groups: [frr]
  data:
    status: installed
r2:
  hostname: 192.168.0.2
  groups: [frr]
  data:
    status: installed
srl1:
  hostname: 192.168.0.3
  groups: [srlinux]
  data:
    status: installed
r4:
  hostname: 192.168.0.4
  groups: [frr]
  data:
    status: planned
EOF
python3
```

Then, at the `>>>` prompt:

```text
>>> from nornir import InitNornir
>>> nr = InitNornir(config_file="config.yaml")
>>> nr.inventory.hosts
{'r1': Host: r1, 'r2': Host: r2, 'srl1': Host: srl1, 'r4': Host: r4}
>>> nr.inventory.hosts["srl1"].platform, nr.inventory.hosts["srl1"].username
('nokia_srl', 'admin')
>>> nr.inventory.hosts["r4"]["status"]
'planned'
>>> exit()
```

| Line | What it does |
|---|---|
| `InitNornir(config_file="config.yaml")` | reads config.yaml and, through it, the three inventory files |
| `.inventory.hosts` | a dictionary of host name to host |
| `.platform`, `.username` | resolved through host, groups, defaults |
| `host["status"]` | square brackets read the host's own `data` |

### What happened

Nornir found four hosts, in the order of the file. srl1's platform and user came from group `srlinux`, which answers the Predict: `admin`, from `groups.yaml`. `status` is data of your own: Nornir doesn't know what it means, but you can filter on it.

There is no password anywhere in the inventory. The script sets each host's password from secrets.json when it starts, so the inventory can go into version control and the secret can't.

```quiz
question: "groups.yaml says frr hosts use username netops. r1's entry in hosts.yaml says username: ops2. Which does Nornir use for r1?"
choices:
  - text: "ops2: the host's own value comes before its group's"
    correct: true
    why: "Nornir looks at the host first, then its groups, then the defaults, and takes the first value it finds."
  - text: "netops, because groups override hosts"
    why: "It's the other way round: the most specific place wins."
  - text: "Nornir refuses the inventory because the two disagree"
    why: "Overriding a group's value for one host is the normal, intended use."
```

## Part 2 — One task, every router, at the same time

### The idea

The task has one job: for the host it runs on, read the BGP sessions and say how many are up. The only thing that differs between FRR and SR Linux is the command and the shape of the JSON. So the task picks the command by `task.host.platform`, and a small function turns either JSON into a list of states.

On srl1 the command is SR Linux's `info from state network-instance default protocols bgp neighbor * session-state | as json`: the state of every neighbor's `session-state`, printed as JSON (`| as json` is SR Linux's output modifier). Its reply has the same shape as the JSON Remote Procedure Call (JSON-RPC) answer in `py-net-api`, a `neighbor` list, because both follow SR Linux's data model:

```text
{
  "neighbor": [
    {
      "peer-address": "10.0.2.0",
      "session-state": "established"
    },
    {
      "peer-address": "10.0.3.0",
      "session-state": "established"
    }
  ]
}
```

```show
title: "Three routers, in parallel"
text: Step through sessions.py with the threaded runner.
simplifies: "Each SSH session is drawn as one request and one reply; the real logins take several packets each."
simulate:
  - caption: "nr.filter(status=\"installed\") leaves r1, r2 and srl1. The runner starts bgp_sessions for all three at once, each in its own thread."
    send:
      - {path: [ctl, sw1, r1], label: "vtysh … json", color: "#1c7ed6"}
      - {path: [ctl, sw1, r2], label: "vtysh … json", color: "#1c7ed6"}
      - {path: [ctl, sw1, srl1], label: "info … | as json", color: "#1c7ed6"}
  - caption: "Each router answers when it is ready, in any order. A slow one delays only its own thread."
    send:
      - {path: [srl1, sw1, ctl], label: "JSON", color: "#2b8a3e"}
      - {path: [r1, sw1, ctl], label: "JSON", color: "#2b8a3e", at: 0.3}
      - {path: [r2, sw1, ctl], label: "JSON", color: "#2b8a3e", at: 0.5}
  - caption: "Each thread's task returns one line of text, and Nornir files it under its host. The script prints them in inventory order."
```

**Predict.** The run takes about as long as the slowest router, not the sum of all three. Why?

**Task 2.** Write `/root/py/scale/sessions.py` and run it:

```bash on:ctl
cd /root/py/scale
cat > sessions.py <<'EOF'
# sessions.py: one Nornir task, run on every installed router at once: count its Established BGP sessions
import json
from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

# the command that prints a router's BGP sessions as JSON, per Netmiko platform
COMMANDS = {
    "linux": 'vtysh -c "show bgp summary json"',
    "nokia_srl": "info from state network-instance default protocols bgp neighbor * session-state | as json",
}


def session_states(platform, text):
    """Turn one router's JSON output into a list of session states, in lower case."""
    data = json.loads(text)
    if platform == "linux":
        return [peer["state"].lower() for peer in data["ipv4Unicast"]["peers"].values()]
    return [n["session-state"] for n in data["neighbor"]]


def bgp_sessions(task):
    """The task Nornir runs on each host: read its sessions and say how many are up."""
    reply = task.run(task=netmiko_send_command, command_string=COMMANDS[task.host.platform])
    states = session_states(task.host.platform, reply.result)
    return f"{states.count('established')} of {len(states)} BGP sessions Established"


nr = InitNornir(config_file="/root/py/scale/config.yaml")
with open("/root/py/secrets.json") as f:
    secrets = json.load(f)
for host in nr.inventory.hosts.values():
    host.password = secrets["frr" if host.platform == "linux" else "srlinux"]["password"]

installed = nr.filter(status="installed")
results = installed.run(task=bgp_sessions)
for name, multi in results.items():
    print(name, multi.result)
EOF
time python3 sessions.py
```

| Line | What it does |
|---|---|
| `COMMANDS = {…}` | a dictionary from platform to command, so the task looks its command up instead of using `if` |
| `task.run(task=netmiko_send_command, command_string=…)` | runs Netmiko's task for this host; `reply.result` is the command's output |
| `states.count('established')` | how many items of the list equal that string; `.lower()` made FRR's `Established` match |
| `host.password = …` | sets each host's password at run time, from secrets.json |
| `nr.filter(status="installed")` | a new Nornir object with only the hosts whose data matches |
| `multi.result` | a multi-result's `.result` is its first result's: what `bgp_sessions` returned |

`time` in front of the command prints how long it took.

### What happened

```text
r1 2 of 2 BGP sessions Established
r2 2 of 2 BGP sessions Established
srl1 2 of 2 BGP sessions Established
```

One task, written once, ran on three routers and two operating systems. Nornir opened the three SSH sessions at the same time, so the total time (`real` in `time`'s output, measured `0m2.800s`) is about one router's login and command, not three. That is the Predict: the threads wait for their routers side by side.

r4 wasn't in the run at all: `filter()` left it out, because its status is `planned`. The next task runs on everything and lets r4 fail, to see what Nornir does with a host that isn't there.

```quiz
question: "num_workers is 10 and the inventory has 25 routers. How does the threaded runner handle them?"
choices:
  - text: "It runs 10 at a time; when one finishes, the next waiting host starts, until all 25 are done"
    correct: true
    why: "num_workers caps how many hosts run at once; the rest queue for a free thread."
  - text: "It runs the first 10 and skips the other 15"
    why: "Every host runs; the limit only spreads them out over time."
  - text: "It ignores the setting and starts all 25 at once"
    why: "The cap is what keeps a big run from opening hundreds of SSH sessions at the same moment."
```

## Part 3 — Reporting every host, failed ones too

### The idea

A report that quietly leaves out the routers that failed is worse than no report: it looks complete. The script must list every host in the inventory, say which failed and why, and exit with a status that tells a scheduler something went wrong.

| On the aggregated result | Means |
|---|---|
| `results.failed` | `True` if any host failed |
| `results.failed_hosts` | a dictionary of only the failed hosts |
| `multi.failed` | this host failed |
| `r.exception` | a result's exception, or `None`; for a failed host both your task and the `netmiko_send_command` inside it carry one, and the inner one, last in the list (`[-1]` counts from the end), says what really happened |

```show
title: SSH attempts from ctl
text: "Run python3 report.py while this card is live: r1, r2 and srl1 answer, and r4's address gets no answer at all."
live:
  link: ctl:eth1
  filter: SSH
```

**Predict.** Nothing answers at r4's address. Will r1's line still be in the report, and will the run take much longer than `sessions.py` did?

**Task 3.** Write `/root/py/scale/report.py`, which runs the same task on every host, writes `report.txt` and exits 1 if any host failed:

```bash on:ctl
cd /root/py/scale
cat > report.py <<'EOF'
# report.py: run the BGP task on every router in the inventory and report each one, failed ones included
import json
import sys
from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

COMMANDS = {
    "linux": 'vtysh -c "show bgp summary json"',
    "nokia_srl": "info from state network-instance default protocols bgp neighbor * session-state | as json",
}


def session_states(platform, text):
    """Turn one router's JSON output into a list of session states, in lower case."""
    data = json.loads(text)
    if platform == "linux":
        return [peer["state"].lower() for peer in data["ipv4Unicast"]["peers"].values()]
    return [n["session-state"] for n in data["neighbor"]]


def bgp_sessions(task):
    """The task Nornir runs on each host: read its sessions and say how many are up."""
    reply = task.run(task=netmiko_send_command, command_string=COMMANDS[task.host.platform])
    states = session_states(task.host.platform, reply.result)
    return f"{states.count('established')} of {len(states)} BGP sessions Established"


nr = InitNornir(config_file="/root/py/scale/config.yaml")
with open("/root/py/secrets.json") as f:
    secrets = json.load(f)
for host in nr.inventory.hosts.values():
    host.password = secrets["frr" if host.platform == "linux" else "srlinux"]["password"]

results = nr.run(task=bgp_sessions)
lines = []
for name, multi in results.items():
    if multi.failed:
        errors = [r.exception for r in multi if r.exception]
        lines.append(f"{name} FAILED {type(errors[-1]).__name__}")   # the innermost failure
    else:
        lines.append(f"{name} OK {multi.result}")

with open("/root/py/scale/report.txt", "w") as out:
    out.write("\n".join(lines) + "\n")
print("\n".join(lines))
print(f"{len(results) - len(results.failed_hosts)} of {len(results)} hosts OK")
sys.exit(1 if results.failed else 0)
EOF
time python3 report.py; echo "exit $?"
```

| Line | What it does |
|---|---|
| `nr.run(task=bgp_sessions)` | no filter this time: all four hosts |
| `if multi.failed:` | the host's task raised an exception, which Nornir caught |
| `"\n".join(lines) + "\n"` | the lines joined with newlines, and one at the end |
| `sys.exit(1 if results.failed else 0)` | a **conditional expression**: 1 when anything failed, else 0 |

### What happened

```text
r1 OK 2 of 2 BGP sessions Established
r2 OK 2 of 2 BGP sessions Established
srl1 OK 2 of 2 BGP sessions Established
r4 FAILED NetmikoTimeoutException
3 of 4 hosts OK
exit 1
```

ctl asked the local area network (LAN) who has `192.168.0.4` (an Address Resolution Protocol, ARP, request) and nobody answered, so after about 3 seconds the kernel gave up with "No route to host", and Netmiko raised `NetmikoTimeoutException`, "TCP connection to device failed" (the Transmission Control Protocol, TCP, carries SSH). A router that is powered but silent would have used up the whole 5-second `conn_timeout` from `defaults.yaml` instead. Nornir caught the exception, marked r4 failed and kept the other three results, so the report has all four hosts. The run took about 3 seconds (measured: `real 0m3.210s`), against 2.8 for `sessions.py`: the other three finished in their own threads while r4's waited. That answers the Predict.

`nornir.log` in the same folder holds the full traceback of every failure, so the report stays one line per host and the detail is still there for whoever investigates.

**What if.** Fail a host that *is* installed. Take r2's management port down, run the report, and bring it back up:

```console
labctl link py-net-scale r2:eth1 down
```

Run `python3 report.py; echo "exit $?"` on ctl: r2 now fails too (`2 of 4 hosts OK`), and r1's own line still says 2 of 2, because r2's BGP sessions run over the r1–r2 link, not the management LAN. Then reconnect it:

```console
labctl link py-net-scale r2:eth1 up
```

```quiz
question: "report.py exits 1. A colleague's wrapper treats any non-zero exit as \"the whole run is invalid\" and throws the report away. What is the better design?"
choices:
  - text: "Keep the report: the exit status says something failed, and the report says which hosts and why"
    correct: true
    why: "Partial results are still results; the status is a signal to look, the report is what to look at."
  - text: "Make report.py always exit 0, so the report is kept"
    why: "Then a scheduler can't tell a clean run from one with a dead router."
  - text: "Stop at the first failed host"
    why: "That hides the state of every router after it, which is exactly what Nornir is designed to avoid."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check py-net-scale
```

## Security lens

- One script now logs in to every router in the inventory at once. Whoever can edit `hosts.yaml` decides where ctl sends its passwords: keep the inventory under review, as `bash-git` does for scripts.
- Ten parallel logins look like an attack to a router with login rate limits or intrusion detection. Agree a sensible `num_workers` with whoever runs the routers.
- Read-only tasks should use read-only accounts; a task that pushes configuration to every host at once is also a way to break every host at once. Try changes on one host, or a few, with `nr.filter()` first.
- `nornir.log` holds full tracebacks, which can include addresses and commands: keep it as private as the scripts.

## Further consideration

1. routers.json and hosts.yaml now describe the same routers twice. How would you keep them in one place (a Nornir inventory plugin that reads routers.json, or a source of truth such as NetBox)?
2. A task that changes configuration fails on 3 of 50 routers. What should the script do about the 47 that succeeded?

## Reference

- [Nornir tutorial, Inventory](https://nornir.readthedocs.io/en/latest/tutorial/inventory.html): hosts, groups, defaults and how values are inherited (Part 1)
- [Nornir tutorial, Processing results](https://nornir.readthedocs.io/en/latest/tutorial/task_results.html): aggregated results, multi-results, `failed_hosts` (Parts 2–3)
- [Nornir tutorial, Failed Tasks](https://nornir.readthedocs.io/en/latest/tutorial/failed_tasks.html): Nornir carries on past a failed host (Concepts, Part 3)
- [Nornir docs, Configuration](https://nornir.readthedocs.io/en/latest/configuration/index.html): the threaded runner, `num_workers`, `raise_on_error` (Concepts)
- [nornir_netmiko](https://github.com/ktbyers/nornir_netmiko): the `netmiko_send_command` task (Part 2)
- [Netmiko supported platforms](https://ktbyers.github.io/netmiko/PLATFORMS.html): `linux` and `nokia_srl` (Concepts)
- [Nokia SR Linux 25.10, CLI output formats](https://documentation.nokia.com/srlinux/25-10/books/config-basics/cli-interface.html): `info from state` and `| as json` (Part 2)
- [Python tutorial, More on Lists](https://docs.python.org/3/tutorial/datastructures.html#more-on-lists): `list.count()`, and [conditional expressions](https://docs.python.org/3/reference/expressions.html#conditional-expressions) (Parts 2–3)
