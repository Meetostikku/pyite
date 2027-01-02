# Python troubleshooting

## Introduction

**What this lab is about.** A script that stops with a traceback is easy to notice. A script that
finishes and quietly gets something wrong is harder. `py-primer` put it this way: a script has no eyes,
and carries on unless it was written to check each answer. So when a user reports that a script
misbehaves, the job is to find out what the script really did, not what it printed. This lab teaches a
method for that, one you can use on any broken script: reproduce the problem the user's way, look
inside the script, ask the other side, change one thing, and confirm.

**Where this lab fits.** This is the last lesson of the `auto-python` module, after the "Python for
network automation" series (`py-net-basics` to `py-net-netconf`). It uses what the earlier lessons
taught: reading data files from `py-reading-data-formats` and `py-net-basics`, logins from `py-net-ssh`
and application programming interface (API) calls from `py-net-api`. After it, the Automation subject goes on to the `automation` module.

## Before you start

- `py-reading-data-formats`: JavaScript Object Notation (JSON) and YAML Ain't Markup Language (YAML), and how a program turns their text into values.
- `py-net-basics`: running a script, reading files, loops, functions and `if`.
- `py-net-ssh`: logging in to an FRR router with Netmiko and reading `show ... json` output.
- `py-net-api`: calling SR Linux's JSON remote procedure call (JSON-RPC) application programming interface (API) with `requests`, status codes and errors.

You also need to be at home in a Linux shell: change folder, read a file, edit it and run a script.

## Scenario

The network team runs three small Python scripts on `ctl`, its automation host. All three ran fine last month. This week, three tickets about them are waiting. Each ticket is about one small fault, in a script or in the data a script reads.

The users describe what they saw, and that is not always where the fault is. So work the tickets one at a time, in the same five steps:

1. Reproduce the problem the way the user runs the script.
2. Look at what the script really holds, or where it really waits.
3. Compare that with what the other side (the file, the router, the server) really said.
4. Fix the cause with the smallest change.
5. Confirm with the user's own command, and with the device's own state.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `ctl` | Linux (Debian 13), Python 3.13 | the automation host you work on | `eth1` `192.168.0.10/24` |
| `sw1` | Linux bridge | the management switch | (none: a switch) |
| `r1` | FRR 10.4, Autonomous System (AS) 65001 | a router; the way to the rest of the company network | `eth1` `192.168.0.1/24`, `eth2` `10.0.1.0/31`, `lo` `10.255.0.1/32` |
| `r2` | FRR 10.4, AS 65002 | a router | `eth1` `192.168.0.2/24`, `eth2` `10.0.1.1/31`, `lo` `10.255.0.2/32` |
| `srl1` | Nokia SR Linux 25.10 | a switch-router managed over its JSON-RPC interface, which runs over the Hypertext Transfer Protocol (HTTP) | `ethernet-1/1.0` `192.168.0.3/24` |

`r1` and `r2` run a Border Gateway Protocol (BGP) session over `r1–r2`. Every node's first port is on the management local area network (LAN) through `sw1`, and that is the network the scripts use. `ctl` reaches the rest of the company, `10.0.0.0/8`, through `r1`.

| Ticket | From | What they wrote |
|---|---|---|
| 1 | the contracts manager | "The site report for the support contract is wrong. It lists r2 under a country called *False*, and r1's building code as *74*. Both are right in `devices.yml`." |
| 2 | the operations team | "The morning BGP report used to take a few seconds. Since r3 was added to `routers.json`, it takes over two minutes, and r2's line only comes at the very end. We know r3's link isn't up until next month." |
| 3 | the field engineer | "`set_descriptions.py` says *done* and *HTTP 200*, but srl1's ports still have no descriptions." |

The scripts are in `/root/netops`, one folder per ticket, and each runs from its own folder. You are `root` on `ctl`; open the files with `less` or your editor. The **Tests** panel has one button per ticket that runs the user's own command, and **srl1's interface descriptions** shows what `srl1` really holds.

> **What's real here.** Every node is a container on the lab's virtual machine (VM). On `ctl`, Python 3.13.5, PyYAML 6.0.2, Netmiko 4.5.0 and requests 2.32.3 are Debian 13's own packages. `r1` and `r2` run FRR 10.4 with a real BGP session and real OpenSSH servers, and `srl1` runs SR Linux 25.10.1's own JSON-RPC server. So every value, wait and reply you see is genuine.
>
> Two parts of the story are staged. There is no `r3`: its address, `10.20.0.1`, is in the Bergen office's network, and `r1` stands in for Bergen's missing link by dropping every packet for that network without a reply, as a dead link or a silent firewall does. And `srl1` is reached with the lab's default `admin` account over plain HTTP; the Security lens says why a real network shouldn't.

## Concepts for this lab

### A method for every broken script

A script that "suddenly" does the wrong thing, with no error, usually does so for one of three reasons:

- a value isn't what you think it is at some line;
- the script waits somewhere you didn't expect;
- the script believes an answer that didn't say what it seems to say.

The method below finds out which. It is a loop: you go round it until the user's command works.

```mermaid
flowchart TD
  A["Reproduce it the user's way: same folder, same command"] --> B["Read what it printed, any traceback, and its exit status: echo $?"]
  B --> C["Look inside: the values it holds, or the line it waits on"]
  C --> D["Ask the other side: the file, the router, the server"]
  D --> E["Change one thing, then run the user's command again"]
  E -->|still wrong| C
```

**Reproduce it the user's way.** Each of these scripts opens its data file by a relative name, such as `devices.yml`. A relative name is looked up in the *current working directory*, the folder the program was started from, so `python3 site_report.py` must run from the script's own folder. That is why every command below starts with `cd`.

**Read the exit status.** Every program ends with a number, its exit status: 0 means success, anything else means failure. `echo $?` straight after a command prints it. A Python script exits with 0 when it reaches its end, with 1 when an exception stops it, and with whatever number it gives `sys.exit()` (Python manual, `sys.exit`). Other programs and checks read that number, not the words the script prints.

**Read a traceback from the bottom.** When an exception stops a script, Python prints a *traceback*: the chain of function calls that were running, oldest first, then the exception itself. Here is a small one:

```bash on:ctl
python3 -c 'router = {"name": "r1"}; print(router["host"])'
```

```text
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    router = {"name": "r1"}; print(router["host"])
                                   ~~~~~~^^^^^^^^
KeyError: 'host'
```

The last line names the exception (`KeyError`) and its detail (the missing key, `'host'`). The lines above it say where: the file, the line number and the function (`<module>` means the top level of the script). In a long traceback, the frames at the bottom are often inside a library. The useful frame is usually the last one in *your* file: that is your line that called into the library.

**Look at the values, not at the printout.** `print()` shows a value the way a person would read it, so different things can look the same. `repr()` shows a value the way Python would write it, and `type()` names its type:

```bash on:ctl
python3 -c 'a = 10; b = "10"; print(a, b); print(repr(a), repr(b)); print(type(a), type(b))'
```

```text
10 10
10 '10'
<class 'int'> <class 'str'>
```

The first line can't tell the number from the text; the second and third can. Python's manual describes both functions under "Built-in Functions". `pprint.pprint()` prints a big dictionary or list with one item per line, and `python3 -i script.py` runs a script and then leaves you at Python's `>>>` prompt with all its variables still there, so you can look at each one. Type `exit()` or press Ctrl-D to leave.

**Ask the other side.** A script's own message ("done", "wrote report.txt") is the script's opinion. The evidence is elsewhere: the bytes of the file it read, what the router says, the whole reply the server sent. So for every ticket, read the other side directly, with a tool that isn't the script.

**Change one thing.** Make the smallest change that removes the cause, keep the rest as its author wrote it, and run the user's command again. If you change three things at once, you won't know which one mattered.

This table is the method as questions, with the tool that answers each:

| Question | Tools |
|---|---|
| did it fail, and how? | the output, the traceback's last line, `echo $?` |
| what does a variable really hold? | `python3 -i script.py`, then `repr(x)`, `type(x)`, `pprint.pprint(x)` |
| how long does it take, and where does it wait? | `time python3 script.py`; Ctrl-C and the traceback it prints; `ss -tn` |
| what did the other side really say? | `cat` the file; `vtysh` on the router; the whole reply, or the same request with `curl` |
| did the change really happen? | read the state back on the device, with its own command line |

## Part 1 — Ticket 1: the site report is wrong

### Where to look

There is no error: the script runs, exits 0 and writes a report. So the problem is a value. Some value in the report isn't what the contracts manager expects, and the question is where it became wrong: in the file, in the loading, or in the script's own code. Start with what the user sees, then compare it with the file:

```bash on:ctl
cd /root/netops/site-report
python3 site_report.py; echo "exit status $?"
cat report.txt
cat devices.yml
```

| Command | What it does |
|---|---|
| `cd /root/netops/site-report` | moves into the script's folder, so `devices.yml` and `report.txt` are found there |
| `python3 site_report.py; echo "exit status $?"` | runs the report as the contracts manager does, then prints its exit status |
| `cat report.txt` | shows the report the script wrote |
| `cat devices.yml` | shows the data file exactly as it is written, comments included |

A YAML file is text, and the script never sees that text. It sees what a *loader* made of it: `yaml.safe_load()` reads the text and returns Python values, dictionaries for mappings, lists for sequences, and a string, number, `True`/`False` or `None` for each single value (PyYAML documentation). This card is what the loader does with each value:

```show
title: "From YAML text to Python values"
text: "A small YAML file of neutral values, loaded with yaml.safe_load: for each line, what Python gets and its type."
simplifies: "Five lines that are not from this ticket's file; the YAML parser's events and full tags are left out, only the type each value gets is drawn."
scene:
  - {type: terminal, host: "root@ctl: /tmp/apy", prompt: "#", from: "throwaway run on py-net ctl, PyYAML 6.0.2, Python 3.13.5"}
  - type: table
tables:
  "text → value":
    columns: [in the file, Python gets, type]
    rows: []
simulate:
  - caption: "The file: five keys, each with one value. Only the first value is in quotes."
    run:
      cmd: cat neutral.yaml
      out: |
        quoted: "10"
        number: 10
        decimal: 1.10
        flag: true
        name: r1
      hl: {"quoted: \"10\"": info}
  - caption: "The loader reads the structure first: key: value lines make a mapping, so the whole file becomes one dict. repr() shows each value as Python would write it, type() names its type."
    run:
      cmd: python3
      out: |
        >>> values = yaml.safe_load(open("neutral.yaml"))
        >>> for key, value in values.items(): print(key, repr(value), type(value).__name__)
        ...
  - caption: "A value in quotes is always a string, whatever it holds: \"10\" stays the text '10'."
    run:
      out: quoted '10' str
      hl: {"'10' str": info}
    tables: {"text → value": {set: [["quoted: \"10\"", "'10'", str]]}}
  - caption: "A plain value gets a type from what it looks like, and the first pattern that matches decides: 10 is a whole number, 1.10 a decimal number, which Python writes as 1.1."
    run:
      out: |
        number 10 int
        decimal 1.1 float
      hl: {"1.1 float": warn}
    tables: {"text → value": {set: [["number: 10", "10", int], ["decimal: 1.10", "1.1", float]]}}
    mark: {"text → value": {"decimal: 1.10": {Python gets: warn}}}
  - caption: "true matches the Boolean pattern. r1 matches nothing, so it stays a string. The same-looking text can come out as different types, and print() alone won't show which."
    run:
      out: |
        flag True bool
        name 'r1' str
      hl: {"True bool": info, "'r1' str": info}
    tables: {"text → value": {set: [["flag: true", "True", bool], ["name: r1", "'r1'", str]]}}
```

So load the file yourself and look at every value the way Python holds it. `python3 -i` runs the script, then leaves you at the `>>>` prompt with its variable `devices` still there:

```bash on:ctl
python3 -i site_report.py
```

Then, at the `>>>` prompt:

```on:ctl
for device in devices:
    print({key: (value, type(value).__name__) for key, value in device.items()})

```

| Part | What it does |
|---|---|
| `for device in devices:` | goes through the list of devices the script loaded, one dictionary at a time |
| `{key: (... ) for key, value in device.items()}` | builds a new dictionary with the same keys, where each value is replaced by a pair: the value itself and its type |
| `type(value).__name__` | the name of the value's type: `str`, `int`, `bool`... |
| the empty line at the end | tells the `>>>` prompt that the `for` block is finished, so it runs |

Printing a pair, or a dictionary, shows each value with `repr()`, so text appears in quotes and numbers don't.

**Predict.** For each device, which values have the type you'd expect from the text in the file, and which don't? The comments at the top of `devices.yml` say what each field should hold.

**Task 1.** Make `site_report.py` write the report the team expects: each device listed under its country's two-letter code, with its four-digit building code, as `devices.yml`'s comments describe. Test it with **Monthly site report**.

**What the check confirms.** It deletes `report.txt`, runs `site_report.py` from its folder, and passes when the report has the heading line, each of the three countries on a line of its own in the file's order, and each device under it with the building code and address that `devices.yml` gives it.

## Part 2 — Ticket 2: the BGP report crawls

### Where to look

A script that is slow and prints nothing while it is slow is waiting for something. The questions are what it is waiting for, and why it waits so long. So first measure, then catch it in the act:

```bash on:ctl
cd /root/netops/bgp-report
cat routers.json
time python3 bgp_report.py
```

| Command | What it does |
|---|---|
| `cat routers.json` | shows the list of routers the report visits, in the order it visits them |
| `time python3 bgp_report.py` | runs the report and then prints how long it took. `real` is the time on the clock; `user` and `sys` are the time the processor actually spent on it, in the program and in the kernel. A large `real` with small `user` and `sys` means the program spent its time waiting, not working (bash manual, "Pipelines", the `time` keyword) |

Run it again and, while it hangs, press **Ctrl-C**. Ctrl-C sends the program an interrupt, and Python turns that into a `KeyboardInterrupt` exception, raised wherever the program happens to be (Python manual, "Built-in Exceptions"). So the traceback it prints is a photograph of the exact line it was waiting on. Read it from the bottom, then find the last frame in `bgp_report.py` itself.

A second view comes from outside the program. `ss` lists the computer's network connections, with the state of each one:

```bash on:ctl
python3 bgp_report.py > /tmp/report.txt &
sleep 5; ss -tnp
```

| Part of the command | What it does |
|---|---|
| `python3 bgp_report.py > /tmp/report.txt &` | starts the report in the background (`&`), with its output going to a file, so the prompt comes back at once |
| `sleep 5` | waits five seconds, so the report is well into its run |
| `ss -tnp` | lists Transmission Control Protocol (TCP) connections (`-t`), with addresses and ports as numbers instead of names (`-n`), and the process that owns each one (`-p`) |

In the output, each line is one connection: its `State`, two queue counters, the local address and port, the peer's address and port, and the process. Port 22 is Secure Shell (SSH), which is how Netmiko logs in. The report keeps running in the background until it ends by itself; `jobs` shows whether it still is, and `cat /tmp/report.txt` shows what it printed.

A TCP connection starts with a handshake: the client sends a *SYN* (synchronize) segment, the server answers with a SYN-ACK (acknowledgment), and the client acknowledges that (Request for Comments (RFC) 9293 §3.5). Until the answer comes, the client's side of the connection is in the state `SYN-SENT`. This card is what happens when the answer never comes:

```show
title: "A connection nobody answers"
text: "Step through a TCP connection attempt to an address whose packets are dropped without a reply."
simplifies: "The waits are drawn as steps; on the wire they double each time, from one second. ARP, the frames on sw1 and r1's forwarding are left out."
stage:
  nodes:
    ctl: {at: [40, 130], kind: host, label: "ctl"}
    r1: {at: [260, 130], kind: router, label: "r1"}
    gone: {at: [480, 130], icon: "✖", label: "10.20.0.1, no reply"}
  links:
    - ctl-r1
    - r1-gone
tables:
  "who gives up":
    columns: [clock, gives up]
    rows:
      - ["the program's own timeout", "when the time it asked for has passed"]
      - ["the kernel's SYN retries", "after its last retry: about 127 s (tcp_syn_retries = 6)"]
simulate:
  - caption: "The program asks the kernel to connect to port 22. The kernel sends a SYN and the connection waits in SYN-SENT."
    send: [{from: ctl, to: r1, label: "SYN", color: "#1c7ed6"}]
  - caption: "r1 drops it: nothing comes back, not even an error. A TCP client can't tell a slow server from a missing one, so it waits."
    send: [{from: r1, to: gone, label: "dropped", color: "#c92a2a"}]
  - caption: "With no answer, the kernel sends the SYN again, waiting twice as long before each new try: one second first (RFC 6298 §2 and §5)."
    send: [{from: ctl, to: r1, label: "SYN again", color: "#1c7ed6"}]
  - caption: "Two clocks are running now. The program may have asked for a timeout of its own; the kernel stops after its last retry. Whichever ends first ends the wait, and the program gets an error it can handle."
```

To watch the real attempts, open this card while a report runs. It shows each SSH segment that leaves `ctl`:

```show
title: "ctl's SSH connections, live"
text: "Run the report (Tests: Morning BGP report) with this card on, and watch the SSH segments between ctl and the management LAN."
live:
  link: ctl:eth1
  filter: tcp port 22
  color: "#1c7ed6"
simulate:
  - path: [ctl, sw1, r1]
    label: SYN
    color: "#1c7ed6"
```

**Predict.** The ticket says r3's link isn't up, so the report can't reach r3; that part is expected. The question is how long it takes to decide. Which of the card's two clocks ended the wait you timed? Then read the line in `bgp_report.py` that opens the connection, and look up each setting it passes.

The traceback names the files and calls it went through: Netmiko's connection class, then Paramiko, the SSH library underneath. Each one documents its settings, readable on `ctl` with `python3 -c 'import netmiko; help(netmiko.BaseConnection.__init__)'` and `python3 -c 'import paramiko; help(paramiko.SSHClient.connect)'` (press `q` to leave the help page).

**Task 2.** Make `bgp_report.py` finish within 20 seconds while r3 is still unreachable, still printing r1's and r2's neighbors, and a line saying r3 is unreachable. Keep r3 in `routers.json`: its link comes up next month. Test it with **Morning BGP report**.

**What the check confirms.** It runs `bgp_report.py` from its folder and stops it if it is still running after 20 seconds. It passes when the run ended by itself with exit status 0, `r1` and `r2` each report their neighbor as `Established`, and `r3` gets an `unreachable` line.

## Part 3 — Ticket 3: HTTP 200, nothing changed

### Where to look

The script says it succeeded, and the device says nothing changed. One of them is wrong, and the device is the one that holds the configuration. So read the device first, then the whole of what it answered:

```bash on:ctl
cd /root/netops/descriptions
cat descriptions.json
python3 set_descriptions.py; echo "exit status $?"
```

```on:srl1
info from running interface * description
```

| Command | What it does |
|---|---|
| `cat descriptions.json` | shows the descriptions the script sends: each interface name with its text |
| `python3 set_descriptions.py; echo "exit status $?"` | runs the script as the field engineer does, then prints its exit status |
| `info from running interface * description` | on `srl1`'s own command line: shows the `description` of every interface (`*`) in the running configuration, the one the switch uses |

JSON-RPC travels inside HTTP, so every reply carries two answers. The HTTP status says whether the HTTP request went through. The body says what the JSON-RPC server made of the call: by the JSON-RPC 2.0 specification, a reply holds either a `result` or an `error` object, never both, and the error has a `code` and a `message` (§5, §5.1). SR Linux puts a `set` request's changes in a private candidate configuration of its own, then applies them (SR Linux "JSON interface"). This card shows the two answers in one reply, from a `get` in `py-net-api` that asked for a path srl1 doesn't have:

```show
title: "Two answers in one reply"
text: "One JSON-RPC call to srl1 carries two answers: the HTTP status says whether the request got through, and the body says whether the call itself worked."
simplifies: "The values come from another lab's run, py-net-api's get with a path that doesn't exist; TCP, the HTTP headers and the login are left out, and SR Linux's list of valid elements is cut to […]. The hand-over inside srl1 is drawn from Nokia's JSON interface page, not captured."
scene:
  type: ladder
  parties: [{script: "ctl · srl_bgp.py"}, {http: "srl1 · HTTP server"}, {rpc: "srl1 · JSON-RPC"}]
  from: "py-net-api, SRL_PATH=/nosuch python3 srl_bgp.py against SR Linux 25.10"
simulate:
  - caption: "The script sends an HTTP POST to /jsonrpc. Its body is the call: method get, one command with a path and a datastore."
    send:
      - from: script
        to: http
        label: "POST /jsonrpc"
        pdu: {proto: HTTP POST, path: /jsonrpc, method: get, command path: /nosuch, datastore: state}
        tag: [method, command path]
  - caption: "The HTTP server accepts the request and hands the body to the JSON-RPC server. Whatever happens next, the HTTP exchange itself has worked."
    send: [{from: http, to: rpc, label: "the call: get /nosuch"}]
  - caption: "The JSON-RPC server checks the path against SR Linux's data model and refuses it: there is no element called nosuch."
    mark: {rpc: "path not valid"}
    send: [{from: rpc, to: http, label: "error object"}]
  - caption: "The reply goes back with status 200 and an error in its body instead of a result. A script that reads only the status would carry on with an answer that isn't there; srl_bgp.py reads the body and stops."
    send:
      - from: http
        to: script
        label: "200 OK, body: error"
        pdu: {proto: HTTP response, status: 200 OK, body has: "error (no result)", message: "Path not valid - unknown element …"}
        tag: [status, body has]
    mark: {script: "exit 1"}
```

So look at the whole reply, not only its status. `python3 -i` leaves you at the `>>>` prompt after the script has run, with its `reply` still there:

```bash on:ctl
python3 -i set_descriptions.py
```

Then, at the `>>>` prompt:

```on:ctl
reply.status_code
reply.text
```

`reply.status_code` is the HTTP status as a number; `reply.text` is the body exactly as the server sent it, as text (requests documentation, "Quickstart"). At the `>>>` prompt, a bare expression prints its value with `repr()`, so you need no `print()`.

You can send the same call without Python at all, which tells you whether a fault is in the script or in the request. `curl` sends one HTTP request and prints the reply:

```bash on:ctl
curl -s -u 'admin:NokiaSrl1!' -H 'Content-Type: application/json' http://192.168.0.3/jsonrpc \
  -d '{"jsonrpc": "2.0", "id": 1, "method": "get", "params": {"commands": [{"path": "/interface[name=ethernet-1/1]/description", "datastore": "running"}]}}'; echo
```

| Part of the command | What it does |
|---|---|
| `-s` | silent: no progress meter |
| `-u 'admin:NokiaSrl1!'` | the user name and password, sent with HTTP basic authentication. The single quotes stop bash from treating `!` as a history command |
| `-H 'Content-Type: application/json'` | an HTTP header that says the body is JSON |
| `http://192.168.0.3/jsonrpc` | `srl1`'s JSON-RPC address on the management LAN |
| `-d '...'` | the request body, which also makes this a POST: a `get` of one path from the running configuration |
| `; echo` | adds a line break, since the reply has none |

**Predict.** Before you look at the reply: if `srl1` refused the request, where in the reply would it say so, and does the script ever look there?

**Task 3.** Make `set_descriptions.py` set every description in `descriptions.json` on `srl1`. Make it report failure, with a message and a non-zero exit status rather than a traceback, whenever `srl1` refuses a change. Test it with **Set srl1's interface descriptions**, then **srl1's interface descriptions**.

**What the check confirms.** The first check runs the script from its folder and then reads the descriptions of `ethernet-1/1`, `ethernet-1/2` and `ethernet-1/3` back from `srl1`'s running configuration, which must hold the three texts in `descriptions.json`. The second gives the script a file of its own, with an interface name `srl1` can't accept, and passes when the script exits with a non-zero status and prints no traceback.

## Summary

- A script that does the wrong thing without an error usually holds a value that isn't what you think, waits somewhere you didn't expect, or believes an answer that said something else.
- Reproduce the problem the user's way first: the same command, run from the script's own folder, because a relative file name is looked up in the folder the program was started from.
- The exit status is what other programs read, not the words the script prints. 0 means success and anything else means failure.
- Read a traceback from the bottom: the last line names the exception, and the last frame in your own file is usually the useful one.
- A printed value can hide what it is. Python can show a value the way it would write it, and name its type, with repr() and type().
- A script's own message is its opinion. The evidence is in the file, on the router or in the server's whole reply, read with a tool that isn't the script.
- You worked three tickets in the same five steps, made the smallest change that removed each cause, and confirmed it with the user's own command and the device's own state.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Reproduce | to make the problem happen again the way the user runs the script | A method for every broken script |
| Relative name | a file name that is looked up in the current working directory | A method for every broken script |
| Current working directory | the folder a program was started from | A method for every broken script |
| Exit status | the number a program ends with: 0 for success, anything else for failure | A method for every broken script |
| Exception | an error that stops a Python script unless the script handles it | A method for every broken script |
| Traceback | the chain of function calls that were running, oldest first, then the exception | A method for every broken script |
| Frame | one entry of a traceback: the file, the line number and the function | A method for every broken script |
| Type | what kind of value it is, which Python can name for you | A method for every broken script |

## Verify

```console
labctl check py-troubleshooting
```

Each check runs the user's own command on `ctl`, from the script's folder. Ticket 3's checks also read `srl1`'s state back, and give the script a file it hasn't seen.

## Security lens

- `set_descriptions.py` holds `srl1`'s admin password in its own text, and sends it over plain HTTP, where anyone on the LAN can read it. A real script reads the secret from outside its code (an environment variable, a vault), uses HTTP Secure (HTTPS), and logs in as an account allowed only what the script needs.
- A script that reports success on a refused change hides failures from people. The same blind spot, in a security change such as an access list, leaves the network open while the change log says it is closed.
- A host that drops connections silently, or accepts them and never answers, can stall your tools: it holds a script, and everything queued behind it, for as long as the script is willing to wait.
- `python3 -i` and `repr()` show every value, passwords included. Read what you paste into a ticket or a chat first.

## Further consideration

1. Ticket 1's file was right to a person and wrong to a program. Which rule for the team's data files would stop the same kind of fault, and how would you check every file against it before a script reads it?
2. The BGP report visits one router after another. If ten routers were down, how long would it take after your fix, and what would running the visits in parallel (as Nornir does, `py-net-scale`) change?
3. After a change through an API, the script could read the value back and compare it. Which faults would that catch that reading the reply doesn't, and what does it cost?
4. Each ticket was found by a user. Which of the three would a test run before the script went into service have caught, and what would that test have needed to include?

## Reference

- Python 3.13 documentation, "Built-in Functions": `repr()`, `type()`, `print()`. https://docs.python.org/3.13/library/functions.html
- Python 3.13 documentation, `sys.exit` and the exit status of a script ended by an exception. https://docs.python.org/3.13/library/sys.html#sys.exit
- Python 3.13 documentation, "Built-in Exceptions": `KeyError`, `KeyboardInterrupt` (raised when the user presses the interrupt key, Ctrl-C), `TimeoutError`. https://docs.python.org/3.13/library/exceptions.html
- Python 3.13 documentation, "Command line and environment": `-i` (inspect interactively after running the script) and `-c`. https://docs.python.org/3.13/using/cmdline.html
- Python 3.13 documentation, `traceback` and "Errors and Exceptions" in the tutorial: how a traceback is laid out. https://docs.python.org/3.13/tutorial/errors.html
- Python 3.13 documentation, `pprint`. https://docs.python.org/3.13/library/pprint.html
- PyYAML documentation: `yaml.safe_load`, the Python types it produces, and that PyYAML implements YAML 1.1. https://pyyaml.org/wiki/PyYAMLDocumentation
- YAML 1.1 type repository: one page per type and the plain values each one matches (Part 1's card). https://yaml.org/type/
- YAML 1.2.2 specification, "Plain Style" and "Recommended Schemas": quoted and plain scalars. https://yaml.org/spec/1.2.2/
- Netmiko 4.5.0: `ConnectHandler`, `BaseConnection` and its connection settings, read on `ctl` with `help(netmiko.BaseConnection.__init__)` and in its source, `netmiko/base_connection.py`. https://ktbyers.github.io/netmiko/docs/netmiko/index.html
- Paramiko 3.5.1 documentation, `SSHClient.connect`: its settings for the TCP connect and the SSH login. https://docs.paramiko.org/en/stable/api/client.html
- tcp(7): `tcp_syn_retries`, default 6, about 127 seconds of retries. https://man7.org/linux/man-pages/man7/tcp.7.html
- RFC 9293 §3.5: the TCP three-way handshake and the SYN-SENT state. https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5
- RFC 6298 §2 and §5: the initial retransmission timeout of one second and the doubling back-off. https://www.rfc-editor.org/rfc/rfc6298.html
- ss(8): `-t`, `-n`, `-p` and the connection states it shows. https://man7.org/linux/man-pages/man8/ss.8.html
- GNU Bash manual, "Pipelines": the `time` keyword and its `real`, `user` and `sys` figures. https://www.gnu.org/software/bash/manual/bash.html#Pipelines
- requests documentation, "Quickstart": `status_code`, `text`, and timeouts. https://requests.readthedocs.io/en/latest/user/quickstart/
- JSON-RPC 2.0 specification, §5 "Response object" and §5.1 "Error object": a reply holds `result` or `error`, never both. https://www.jsonrpc.org/specification
- Nokia SR Linux 25.10, "JSON interface": the `get`, `set` and `validate` methods, paths, datastores and the private candidate. https://documentation.nokia.com/srlinux/25-10/books/system-mgmt/json-interface.html
- Nokia SR Linux 25.10, "Management servers": the JSON-RPC server per network-instance and its `/jsonrpc` address. https://documentation.nokia.com/srlinux/25-10/books/config-basics/management-servers.html
- curl(1): `-s`, `-u`, `-H`, `-d`. https://curl.se/docs/manpage.html
- Measured on this lab's nodes (Python 3.13.5, PyYAML 6.0.2, Netmiko 4.5.0, requests 2.32.3, SR Linux 25.10.1): the tracebacks, timings, `ss` lines and JSON-RPC replies.
