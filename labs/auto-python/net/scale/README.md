# Nornir: one task on every router at once

## Introduction

**What this lab is about.** A script that logs in to one router, then the next, is fine for two
routers and slow for two hundred. And its list of devices, its loop and its error handling are all
code you wrote and have to keep right. Nornir is a Python framework that does that part for you: it
keeps an inventory of hosts, runs one task on many of them at the same time, and collects every
host's result, the failed ones too. This lab turns the Border Gateway Protocol (BGP) check of
`py-net-ssh` into a Nornir task.

**The story so far.** `py-primer` tells why a script beats typing the same command on every router;
this lab is about doing it on many routers at once. Its own story is the framework's.

**Where Nornir came from.** In May 2018 Patrick Ogenstad, one of the project's members, wrote that Nornir was initially created by David Barroso, who also brought the network library Napalm, and that the other members were Kirk Byers (Netmiko's author, per its [license](https://github.com/ktbyers/netmiko/blob/develop/LICENSE)) and himself. It was first called Brigade and renamed because of a naming conflict with another tool ([Ogenstad, "Introducing Nornir - The Python automation framework"](https://networklore.com/introducing-brigade/)).

**Where this lab fits.** This is the fourth lab of the "Python for network automation" series in the
`auto-python` module. It reuses Netmiko from `py-net-ssh` and the error handling of `py-net-api`, and
`py-net-netconf` comes next.

## Before you start

- `py-net-ssh`: Netmiko sessions over Secure Shell (SSH) and FRR's JavaScript Object Notation (JSON) output.
- `py-net-api`: SR Linux's data names (`session-state`), exceptions, and why a timeout matters.

The inventory you edit is written in YAML (YAML Ain't Markup Language), so you need the basics from the module's data formats reading: indentation, mappings and lists.

## Scenario

`bgp_check.py`, the Border Gateway Protocol (BGP) check from `py-net-ssh`, logs in to one router, then the next. That is fine for two routers and slow for two hundred, and its loop, logins and error handling were all your own code. Nornir is a Python framework that does that part for you: it keeps an **inventory** of hosts, runs one **task** on many of them at the same time, and collects each host's result, including the ones that failed. In this lab you describe the lab's routers to Nornir, read BGP state from all of them at once, and write a report that doesn't lose a host because another one failed.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Linux with Python 3.13, Nornir 3.6, nornir-netmiko | the controller | `eth1` `192.168.0.10/24` |
| `r1` | FRRouting (FRR) 10.4, autonomous system (AS) 65001 | router; SSH | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, AS65002 | router; SSH | `eth1` `192.168.0.2/24` |
| `srl1` | Nokia SR Linux 25.10, AS65003 | router; SSH | `e1-1` `192.168.0.3/24` |
| (r4) | planned, not installed | nothing answers | `192.168.0.4` |

The three routers run the Border Gateway Protocol (BGP) in a triangle. The Nornir project in `/root/py/scale` already has its settings, defaults and groups; its host list knows only r1.

## Concepts for this lab

### Why a framework, and why one in plain Python

Every multi-router script ends up writing the same three things: a list of devices, a loop that visits them, and code that keeps going when one fails. Automation frameworks package that part. Most of them, Nornir's documentation notes, "hide the language they are written in by using some cumbersome pseudo-language", one that is almost a full programming language but lacks tools to debug and troubleshoot it. Nornir's answer is to provide "a pure python framework": your tasks are ordinary Python functions ([Nornir documentation](https://nornir.readthedocs.io/en/latest/index.html)).

Patrick Ogenstad, one of the project's members, contrasts it with Ansible, which is written in Python but has you describe the work in its own Domain-Specific Language (DSL): in Nornir you write everything in Python, so the usual Python logging and debugging tools work on your automation too ([Ogenstad, "Introducing Nornir - The Python automation framework"](https://networklore.com/introducing-brigade/)). The other side of that choice: Nornir expects you to write Python, which is what the earlier labs taught.

### An inventory: hosts, groups and defaults

Nornir reads its inventory from three YAML files (Nornir tutorial, "Inventory"):

| File | Holds | In this lab |
|---|---|---|
| `hosts.yaml` | one entry per device: its `hostname` (the address to connect to), its `groups` and free `data` | r1, and you add the rest |
| `groups.yaml` | settings shared by a kind of device | `frr` (platform `linux`, user `netops`) and `srlinux` (platform `nokia_srl`, user `admin`) |
| `defaults.yaml` | what every host gets unless something else says otherwise | a 5-second connection timeout |

When Nornir needs a value for a host, it looks at the host first, then its groups, then the defaults, and takes the first it finds. So r2 needs only its address and its group: the platform and the user come from `frr`. `config.yaml` says where the three files are and which **runner** to use.

The **platform** is the name Netmiko knows the device by: the `device_type` you passed to `ConnectHandler` in `py-net-ssh`. Nornir hands it over for you.

### Tasks, runners and results

A **task** is a Python function that takes one argument, `task`, and does the work for one host: `task.host` is the host it runs for. `nr.run(task=f)` runs `f` once per host. The **threaded** runner runs up to `num_workers` hosts at the same time in **threads**, several lines of work in one Python process, so a host that is slow to answer doesn't hold up the others (Nornir docs, "Configuration"). Unless the configuration says otherwise, threaded is the runner and num_workers is 20.

Threads come with a catch worth knowing. In CPython, the standard Python, the Global Interpreter Lock lets only one thread execute Python code at once. For work that keeps the processor busy, the Python documentation points you to separate processes instead; but it calls threading "an appropriate model if you want to run multiple I/O-bound tasks simultaneously" ([Python docs, threading](https://docs.python.org/3/library/threading.html)). A task that logs in to a router is input/output (I/O) bound: most of its time goes on waiting for the network. Part 2's timing card shows the effect: three logins overlap, and the run takes as long as the slowest router.

A task can call other tasks with `task.run(…)`. The plugin `nornir_netmiko` provides `netmiko_send_command`, a task that opens a Netmiko connection to the host and sends one command; Nornir keeps the connection open for later tasks on the same host.

`nr.run()` returns an **aggregated result**: a dictionary of host name to that host's results. Each host's entry is a **multi-result**, a list with one result per task it ran: `[0]` is your task, `[1]` the `netmiko_send_command` inside it. Every result has `.result` (what the task returned), `.failed` and `.exception` (Nornir tutorial, "Processing results").

### A failed host doesn't stop the others

If a task raises an exception on one host, Nornir catches it, marks that host failed, and carries on with the rest (Nornir tutorial, "Failed Tasks"). The script then decides what a failure means. That is the difference from `bgp_check.py`, where one dead router would have stopped the loop with a traceback.

## Part 1 — Telling Nornir what exists

### The idea

A script that works on many routers needs the list somewhere other than in its code. `routers.json` was a list you read yourself; Nornir's inventory is the same idea in a format Nornir understands, with groups so that what is shared is written once.

```show
title: "Where r2's settings come from"
text: "Nornir looks for each of r2's settings in r2's own entry first, then in its group, then in the defaults, and takes the first value it finds."
simplifies: "The three files are cut to the entries r2 and srl1 use; r1 and r4 are left out of hosts.yaml, and defaults.yaml's connection_options → netmiko → extras levels are folded into one line."
scene:
  - type: tree
    nodes:
      - {id: hosts, label: hosts.yaml}
      - {id: h_r2, parent: hosts, label: r2}
      - {id: h_r2_ip, parent: h_r2, label: "hostname: 192.168.0.2"}
      - {id: h_r2_grp, parent: h_r2, label: "groups: [frr]"}
      - {id: h_r2_data, parent: h_r2, label: "status: installed"}
      - {id: h_srl1, parent: hosts, label: "srl1: groups [srlinux]"}
      - {id: groups, label: groups.yaml}
      - {id: g_frr, parent: groups, label: frr}
      - {id: g_frr_pl, parent: g_frr, label: "platform: linux"}
      - {id: g_frr_user, parent: g_frr, label: "username: netops"}
      - {id: g_srl, parent: groups, label: srlinux}
      - {id: g_srl_pl, parent: g_srl, label: "platform: nokia_srl"}
      - {id: g_srl_user, parent: g_srl, label: "username: admin"}
      - {id: defaults, label: defaults.yaml}
      - {id: d_timeout, parent: defaults, label: "conn_timeout: 5"}
  - {type: terminal, host: "root@ctl: /root/py/scale", prompt: "#", from: "py-net-scale, Nornir 3.6 inventory on ctl"}
simulate:
  - caption: "r2's own entry gives the address to connect to, hostname 192.168.0.2, and its own data: status installed. It also names its group, frr."
    mark: {h_r2_ip: {text: from the host, tone: ok}, h_r2_data: {text: from the host, tone: ok}, h_r2_grp: info}
  - caption: "r2's entry says nothing about platform or username, so Nornir looks in group frr: platform linux, which is Netmiko's device_type, and user netops."
    mark: {h_r2_ip: null, h_r2_data: null, h_r2_grp: null, g_frr_pl: {text: from the group, tone: ok}, g_frr_user: {text: from the group, tone: ok}}
  - caption: "The connection timeout is in neither, so it comes from the defaults: 5 seconds, for every host."
    mark: {g_frr_pl: null, g_frr_user: null, d_timeout: {text: from the defaults, tone: ok}}
  - caption: "At the >>> prompt, the loaded inventory has all four hosts in the file's order. srl1's platform and user resolve through its own group, srlinux."
    mark: {d_timeout: null, h_srl1: info, g_srl_pl: {text: from the group, tone: ok}, g_srl_user: {text: from the group, tone: ok}}
    run:
      cmd: python3
      out: |
        >>> from nornir import InitNornir
        >>> nr = InitNornir(config_file="config.yaml")
        >>> nr.inventory.hosts
        {'r1': Host: r1, 'r2': Host: r2, 'srl1': Host: srl1, 'r4': Host: r4}
        >>> nr.inventory.hosts["srl1"].platform, nr.inventory.hosts["srl1"].username
        ('nokia_srl', 'admin')
      hl: {"('nokia_srl', 'admin')": ok}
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
  - caption: "Each router answers when it is ready. In the lab r1 and r2 answer within half a second and srl1, which takes longer to log in, last: a slow one delays only its own thread."
    send:
      - {path: [r1, sw1, ctl], label: "JSON", color: "#2b8a3e"}
      - {path: [r2, sw1, ctl], label: "JSON", color: "#2b8a3e", at: 0.05}
      - {path: [srl1, sw1, ctl], label: "JSON", color: "#2b8a3e", at: 0.9}
  - caption: "Each thread's task returns one line of text, and Nornir files it under its host. The script prints them in inventory order."
```

```show
title: "Three threads, one clock"
text: "sessions.py with each thread's times written down: when it started, when its SSH login was done, and when the JSON answer was in. The times are milliseconds since the script started."
simplifies: "A copy of sessions.py that also records three times per host; the second of three runs is shown (the others differ by tens of milliseconds)."
scene:
  type: lanes
  lanes: [r1, r2, srl1]
  slots: [{start: "thread starts"}, {login: "SSH login done"}, {answer: "JSON answer in"}]
  from: "py-net-scale, sessions.py with per-host times, Nornir 3.6 threaded runner on ctl"
simulate:
  - caption: "The threaded runner starts bgp_sessions for all three routers at once, each in its own thread, within a millisecond of each other."
    pins: {now: start}
    mark: {r1.start: {text: 27 ms, tone: info}, r2.start: {text: 28 ms, tone: info}, srl1.start: {text: 28 ms, tone: info}}
  - caption: "r1's and r2's logins are done after about a third of a second. srl1 is still logging in: its SSH login takes longer."
    pins: {now: login}
    mark: {r1.login: {text: 331 ms, tone: ok}, r2.login: {text: 331 ms, tone: ok}, srl1.login: {text: "still logging in", tone: warn}}
  - caption: "The FRR routers' JSON is in at 465 ms, and those two threads are done. They didn't wait for srl1."
    pins: {now: answer}
    mark: {r1.answer: {text: 465 ms, tone: ok}, r2.answer: {text: 466 ms, tone: ok}}
  - caption: "srl1's login finishes at 2672 ms and its answer at 2806 ms. The run ends with the slowest host, 2.8 s in all, not the sum of the three."
    mark: {srl1.login: {text: 2672 ms, tone: ok}, srl1.answer: {text: 2806 ms, tone: ok}}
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

```show
title: "Every host in the report, the failed one too"
text: "report.py runs the task on all four hosts. Nornir catches r4's failure, keeps the other three results, and the script says so with its exit status."
simplifies: "time's user and sys lines are left out; the rest is the output as printed."
scene: {type: terminal, host: "root@ctl: /root/py/scale", prompt: "#", from: "py-net-scale, Nornir 3.6 and nornir-netmiko on ctl"}
simulate:
  - caption: "r1, r2 and srl1 answer in their own threads, as in sessions.py: each line is what bgp_sessions returned for that host."
    run:
      cmd: time python3 report.py; echo "exit $?"
      out: |
        r1 OK 2 of 2 BGP sessions Established
        r2 OK 2 of 2 BGP sessions Established
        srl1 OK 2 of 2 BGP sessions Established
      hl: {"srl1 OK": ok}
  - caption: "Nothing answers at r4's address, so Netmiko's connection fails and Nornir marks r4 failed instead of stopping the run. The line names the innermost exception, Netmiko's own."
    run:
      out: r4 FAILED NetmikoTimeoutException
      hl: {NetmikoTimeoutException: bad}
  - caption: "The count says how many hosts made it. The run took about 3 seconds, against 2.8 for sessions.py: the other three finished while r4's thread waited."
    run:
      out: |
        3 of 4 hosts OK
        real	0m3.210s
      hl: {"3 of 4 hosts OK": warn, "0m3.210s": info}
  - caption: "results.failed is True, so sys.exit(1): a scheduler sees that something failed, and report.txt still says which host and why."
    run:
      out: exit 1
      hl: {"exit 1": bad}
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

ctl asked the local area network (LAN) who has `192.168.0.4` (an Address Resolution Protocol, ARP, request) and nobody answered, so after about 3 seconds the kernel gave up with "No route to host", and Netmiko raised `NetmikoTimeoutException`, "TCP connection to device failed" (the Transmission Control Protocol, TCP, carries SSH). A router that is powered but silent would have used up the whole 5-second `conn_timeout` from `defaults.yaml` instead.

Nornir caught the exception, marked r4 failed and kept the other three results, so the report has all four hosts. The run took about 3 seconds (measured: `real 0m3.210s`), against 2.8 for `sessions.py`: the other three finished in their own threads while r4's waited. That answers the Predict.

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

## Summary

- Nornir takes over the parts every multi-router script repeats: the list of devices, the loop over them, and carrying on when one fails. Your tasks stay ordinary Python functions.
- The inventory has hosts, groups and defaults. Nornir looks for a value at the host first, then its groups, then the defaults, so what is shared is written once.
- You described four routers to Nornir and kept every password out of the inventory; the script sets them when it starts.
- The threaded runner works on several hosts at the same time. Logging in is mostly waiting for the network, so the run takes about as long as the slowest router, not the sum of all.
- You wrote one task that works on FRR and SR Linux by choosing its command from the host's platform.
- When a task fails on one host, Nornir marks that host failed and keeps the other results.
- Your report names every host, the failed one too, and exits 1 when any host failed, so nothing is left out quietly.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Inventory | the hosts Nornir knows, with the settings and data of each | An inventory: hosts, groups and defaults |
| Group | settings shared by one kind of device | An inventory: hosts, groups and defaults |
| Defaults | what every host gets unless its own entry or a group says otherwise | An inventory: hosts, groups and defaults |
| Platform | the name Netmiko knows the device by, its device type | An inventory: hosts, groups and defaults |
| Task | a Python function that does the work for one host | Tasks, runners and results |
| Runner | the part that runs a task on the hosts; the threaded one takes several at a time | Tasks, runners and results |
| Thread | one of several lines of work inside one Python process | Tasks, runners and results |
| I/O bound | work that spends most of its time waiting, here for the network | Tasks, runners and results |
| Aggregated result | a dictionary from host name to that host's results | Tasks, runners and results |
| Multi-result | the list of one host's results, one per task it ran | Tasks, runners and results |
| Filter | a selection of only the hosts whose data matches | Part 2 — One task, every router, at the same time |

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
- [Nornir documentation, home page](https://nornir.readthedocs.io/en/latest/index.html): "an automation framework written in python to be used with python", the case against pseudo-languages, "a pure python framework" (Concepts)
- [Nornir docs, Configuration](https://nornir.readthedocs.io/en/latest/configuration/index.html), further: threaded is the default runner, num_workers defaults to 20 (Concepts)
- Patrick Ogenstad, ["Introducing Nornir - The Python automation framework"](https://networklore.com/introducing-brigade/), Networklore, May 5, 2018: created by David Barroso, the other members Kirk Byers and Patrick Ogenstad, the rename from Brigade, the contrast with Ansible's DSL (Concepts, Introduction)
- [Netmiko LICENSE](https://github.com/ktbyers/netmiko/blob/develop/LICENSE): copyright 2016 Kirk Byers, the basis for calling him Netmiko's author (Introduction)
- [Python docs, threading](https://docs.python.org/3/library/threading.html): the CPython implementation note on the GIL and threads for I/O-bound tasks (Concepts)
- [nornir_netmiko](https://github.com/ktbyers/nornir_netmiko): the `netmiko_send_command` task (Part 2)
- [Netmiko supported platforms](https://ktbyers.github.io/netmiko/PLATFORMS.html): `linux` and `nokia_srl` (Concepts)
- [Nokia SR Linux 25.10, CLI output formats](https://documentation.nokia.com/srlinux/25-10/books/system-mgmt/cli-interface.html): `info from state` and `| as json` (Part 2)
- [Python tutorial, More on Lists](https://docs.python.org/3/tutorial/datastructures.html#more-on-lists): `list.count()`, and [conditional expressions](https://docs.python.org/3/reference/expressions.html#conditional-expressions) (Parts 2–3)
