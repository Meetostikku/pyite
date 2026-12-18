# Why automate, and where Python fits

## Before you start

Nothing. This module starts from zero: you don't need to have written a program before. Two lessons
make good background, and neither is required:

- `bash-primer`: what a script is and how Linux runs one, told for bash. Python scripts start the same way.
- `auto-primer`: the network engineer's view of automation, with data models, datastores and gNMI on
  SR Linux routers.

## The big picture

Logging in to one router and typing a command is quick. Logging in to forty routers, typing the same
command, reading forty screens and writing down what you saw takes an afternoon, and you will misread
at least one screen. Automation means handing that work to a program: it logs in, asks, reads the
answer and writes the report, the same way every time.

This module teaches Python, the programming language most network and systems engineers use for that
work. Python is a good first language: its code reads close to plain English, and its libraries
(ready-made code you load into your own program) already know how to log in to routers over Secure
Shell (SSH), call web services and read every common data format. This reading lesson has nothing to
run. It explains the ideas the labs use; each lab then teaches them again, hands on.

```mermaid
flowchart TD
  P["py-primer<br/>(this lesson)"] --> D["py-reading-data-formats<br/>JSON, YAML, Jinja2"]
  D --> B["py-net-basics<br/>scripts, lists, loops, functions"]
  B --> S["py-net-ssh<br/>log in to a router, read JSON"]
  S --> A["py-net-api<br/>call an HTTP API"]
  A --> N["py-net-scale<br/>many devices at once"]
  N --> C["py-net-netconf<br/>change configuration over NETCONF"]
  C --> T["py-troubleshooting<br/>three tickets"]
```

## Concepts for this lesson

- **Program, script.** A list of instructions a computer follows. A *script* is a program kept as a
  plain text file that another program reads and runs line by line.
- **Python interpreter.** The program, `python3`, that reads Python code and carries it out.
- **Value.** One piece of data: a string of text (`"r1"`), a number (`65001`), `True` or `False`,
  or `None`, Python's word for "nothing here".
- **List.** Values in order, written in square brackets: `["r1", "r2", "r3"]`.
- **Dictionary.** Values looked up by name, written in braces: `{"hostname": "r1", "asn": 65001}`.
  Each name (the *key*) leads to one value. Other languages call this a map.
- **Library, module, package.** Code someone else wrote that your program loads. In Python a *module*
  is one file of such code and a *package* is a folder of modules; you load one with `import`.
- **Virtual environment.** A private folder of installed packages for one project, so projects don't
  disturb each other or the operating system.
- **Structured data.** Data whose shape a program can rely on: every value has a name and a type.
  JavaScript Object Notation (JSON) is the format you meet first.
- **Screen-scraping.** Getting data by reading the text a device prints for people, and cutting
  values out of it by position or pattern.

## Why automate

Think of a pilot's checklist. A good pilot knows every step by heart, and still reads the checklist
out loud before every take-off, because memory fails on the hundredth repetition and a checklist
doesn't. A script is a checklist that carries itself out.

Three things follow when a task moves from your hands into a script:

* **Repeatable.** The script runs the same steps in the same order on the fortieth router as on the
  first. It never skips a line because it is late in the day.
* **Reviewable.** A script is text. A colleague can read it before it touches the network, and Git
  keeps every change with who made it and why. Nobody can review what was typed into a terminal last
  week.
* **Fast at scale.** Forty logins by hand are forty logins. A script can open them one after another,
  or many at once (`py-net-scale`), while you do something else.

The trade-off: a script has no eyes. At the keyboard you notice an error and stop. A script carries on
unless it was written to check each answer. That is why the labs spend as much time on checking
results and handling errors as on getting the happy path to work.

```show
title: The same check, typed and scripted
text: "An engineer needs one fact from three routers: is each Border Gateway Protocol (BGP) peer up?"
simplifies: Logging in, passwords and the report file are each one step; the script's code is not shown.
stage:
  nodes:
    eng: {at: [60, 140], icon: "👤", label: engineer}
    script: {at: [260, 140], icon: "📄", label: check_bgp.py}
    r1: {at: [520, 40], kind: router}
    r2: {at: [520, 140], kind: router}
    r3: {at: [520, 240], kind: router}
  links: [eng-script, script-r1, script-r2, script-r3, {a: eng, b: r1}, {a: eng, b: r3}]
tables:
  "the report":
    columns: [router, peers up, how]
    rows: []
simulate:
  - caption: By hand, the engineer logs in to r1, types the show command and reads the screen. It works, and nothing records exactly what was typed or read.
    send: [{from: eng, to: r1, label: "typed by hand", color: "#e8590c"}]
    tables: {"the report": {set: [[r1, "2 of 2", "read off the screen"]]}}
  - caption: On r3 the screen is long and one line is misread. A person at the end of a long afternoon makes this mistake; the report is now wrong and nobody knows.
    send: [{from: eng, to: r3, label: "typed by hand", color: "#e8590c"}]
    tables: {"the report": {set: [[r3, "2 of 2 (wrong)", "misread"]]}}
  - caption: The steps are written down once, as a Python script. Now they have a name, and a colleague can read them.
    send: [{from: eng, to: script, label: "write it once", color: "#1c7ed6"}]
  - caption: The script asks each router the same question and reads the answer as data, not as a picture of text.
    send: [{from: script, to: r1, label: "ask", color: "#1c7ed6"}, {from: script, to: r2, label: "ask", color: "#1c7ed6"}, {from: script, to: r3, label: "ask", color: "#1c7ed6"}]
    tables: {"the report": {set: [[r1, "2 of 2", script], [r2, "1 of 2", script], [r3, "1 of 2", script]]}}
  - caption: "The script's report is right for all three routers, and it runs the same way tomorrow. It finds the r3 peer that was down, which the tired engineer missed."
```

```quiz
question: "A script logs in to 40 routers and one of them refuses the login. What should a well-written script do?"
choices:
  - text: "Note that router as failed in its report, carry on with the other 39, and end with a status that says not everything worked"
    correct: true
    why: "A script has no eyes, so it must check each answer itself and say what failed; `py-net-scale` builds exactly this."
  - text: "Stop at once, so the engineer sees a crash"
    why: "Then 39 routers go unchecked because of one; a crash message also tells less than a report line."
  - text: "Leave that router out of the report quietly"
    why: "A report that hides a failure looks complete and is wrong, the same mistake as the misread screen."
```

## What a script is, and how Python runs it

A computer's processor can't read text. It runs machine code, numbers that mean "add", "compare",
"jump". A Python script is plain text, so something must read the text and do what it says. That
something is the **Python interpreter**, a program called `python3`. It reads the file from the top,
turns each statement into actions, and runs them in order.

You can talk to the interpreter in two ways. The Python tutorial calls the first *interactive mode*:
run `python3` with no file, and it shows a prompt of three greater-than signs, `>>>`. Each line you type
runs at once and its result is printed. This is a calculator you can ask anything; it is how you try an
idea. The second way is to give it a file: `python3 report.py`. Then it "reads and executes a script
from that file", from the first line to the last, with nobody typing.

Here is a whole script, four lines long, as you will write in `py-net-basics`:

```text
import json
routers = json.load(open("routers.json"))
for r in routers:
    print(r["hostname"], r["asn"])
```

Line by line:

- `import json`: load the `json` module, which comes with Python and reads JSON files.
- `routers = json.load(open("routers.json"))`: open the file, read the JSON in it, and keep the result
  under the name `routers`. A name that holds a value is a **variable**.
- `for r in routers:`: repeat the indented lines below once for each item in `routers`, calling the
  current item `r`. This is a **loop**. The colon and the indent are how Python marks which lines are
  inside it; the indent is not decoration.
- `print(r["hostname"], r["asn"])`: print two values from the current item, looked up by their names.

Run with a file listing three routers, it prints three lines (an example; `py-net-basics` uses its own file):

```text
$ python3 report.py
r1 65001
r2 65002
r3 65003
```

A Python script can also start with a `#!` line, `#!/usr/bin/env python3`, and be made executable, so
`./report.py` runs it. The kernel then starts the interpreter for you, exactly as `bash-primer` shows for
bash. When the script ends, its exit status tells whoever started it whether it worked: 0 for success,
anything else for failure. When Python stops on an error it hasn't been told how to handle, it prints a
**traceback**, a report of where it was and what went wrong, and exits with status 1.

```show
title: python3 report.py, from the shell to the output
text: Step through who reads what. The interpreter, not the shell, understands Python.
simplifies: Python compiles the file to an internal form before running it; that step and loading the json module's own file are left out.
stage:
  nodes:
    shell: {at: [60, 60], icon: "🐚", label: your shell}
    py: {at: [300, 60], icon: "⚙", label: python3}
    script: {at: [540, 60], icon: "📄", label: report.py}
    data: {at: [540, 230], icon: "🗂", label: routers.json}
    out: {at: [300, 230], icon: "🖥", label: the screen}
  links: [shell-py, py-script, py-data, py-out]
tables:
  "the interpreter's variables":
    columns: [name, value]
    rows: []
simulate:
  - caption: You type python3 report.py. The shell finds the program python3 and starts it with one argument, the file name.
    send: [{from: shell, to: py, label: "report.py", color: "#1c7ed6"}]
  - caption: The interpreter opens report.py and reads it from the top. Line 1 loads the json module.
    send: [{from: py, to: script, label: "read the lines", color: "#1c7ed6"}]
    tables: {"the interpreter's variables": {set: [[json, "the json module"]]}}
  - caption: Line 2 opens routers.json and turns its text into a Python list of three dictionaries.
    send: [{from: py, to: data, label: "json.load", color: "#e8590c"}, {from: data, to: py, label: "3 routers", color: "#c2255c", at: 0.6}]
    tables: {"the interpreter's variables": {set: [[routers, "a list of 3 dictionaries"]]}}
  - caption: "The loop runs its body once per router. On the first pass r is r1's dictionary, and print writes r1 65001."
    send: [{from: py, to: out, label: "r1 65001", color: "#2b8a3e"}]
    tables: {"the interpreter's variables": {set: [[r, "r1's dictionary"]]}}
  - caption: Two more passes print r2 and r3. Then there are no lines left.
    send: [{from: py, to: out, label: "r2 … r3", color: "#2b8a3e"}]
    tables: {"the interpreter's variables": {set: [[r, "r3's dictionary"]]}}
  - caption: The script ends, its variables disappear, and python3 returns exit status 0 to your shell. Run it again and you get the same three lines.
    send: [{from: py, to: shell, label: "exit status 0", color: "#2b8a3e"}]
    tables: {"the interpreter's variables": {del: [json, routers, r]}}
```

```quiz
question: "report.py has a typo on line 4, and line 2 reads a large file. You run it. When does Python notice the typo?"
choices:
  - text: "It depends on the typo: a spelling mistake in Python's grammar stops it before line 1 runs; a wrong key name is only found when line 4 runs"
    correct: true
    why: "Python checks the grammar of the whole file before running it, but a lookup like r[\"hostnme\"] is valid grammar and fails only when it is carried out, with a traceback."
  - text: "Always before anything runs, because the interpreter reads the whole file first"
    why: "It reads the whole file for grammar, but a misspelt key is perfectly good grammar; it fails only when that line runs."
  - text: "Never: Python skips lines it can't run"
    why: "Python stops at the first error it isn't told to handle and prints a traceback; it never skips a line silently."
```

## The shapes of data: strings, numbers, lists and dictionaries

Every tool in this subject, whether a Python script, an Ansible playbook, an OpenTofu configuration or
a router's JSON output, describes things with the same few shapes. Learn them once and every format
reads the same.

Think of a filing cabinet. A **dictionary** is one folder with labelled tabs: look up the tab
`hostname`, and there is the value `r1`. A **list** is a stack of folders in order: the first, the
second, the third. A folder can hold another folder, and that is how real data looks. Here is one router
described as a Python dictionary, the way a script holds it in memory (values made up for this lesson):

```text
r1 = {
    "hostname": "r1",
    "asn": 65001,
    "bgp_enabled": True,
    "interfaces": [
        {"name": "eth1", "address": "192.168.0.1/24"},
        {"name": "eth2", "address": "10.0.1.0/31"},
    ],
}
```

Reading it shape by shape:

| Part | Shape | What it holds |
|---|---|---|
| `"r1"` | string | text, always in quotes |
| `65001` | number (an integer) | no quotes: Python can add and compare it |
| `True` | Boolean | yes or no; Python writes `True` and `False` with a capital letter |
| `[ … ]` | list | the interfaces, in order |
| `{"name": …, "address": …}` | dictionary | one interface, values found by name |

To reach one value you follow a **path**: from the outside in, a name for each dictionary and a position
for each list. Python counts list positions from 0, so `r1["interfaces"][1]["address"]` means: the value
under `interfaces`, then its second item, then that item's `address`, which is `"10.0.1.0/31"`. Ask for a
name that isn't there, `r1["loopback"]`, and Python stops with a `KeyError` traceback; ask with
`r1.get("loopback")` and you get `None` instead, which your script can test for.

The quotes matter. `65001` is a number and `"65001"` is text that happens to be digits. `65001 + 1` is
`65002`; `"65001" + 1` is an error, because Python won't guess whether you meant to add numbers or to join
text. `py-reading-data-formats` shows how a file format can hand you the wrong one of the two without
telling you.

```mermaid
flowchart LR
  R["r1 (dictionary)"] --> H["hostname: 'r1' (string)"]
  R --> A["asn: 65001 (number)"]
  R --> E["bgp_enabled: True (Boolean)"]
  R --> I["interfaces (list)"]
  I --> I0["[0] dictionary<br/>name: 'eth1'<br/>address: '192.168.0.1/24'"]
  I --> I1["[1] dictionary<br/>name: 'eth2'<br/>address: '10.0.1.0/31'"]
```

```show
title: Following a path into r1's data
text: "Step through r1[\"interfaces\"][1][\"address\"], one lookup at a time, then a name that isn't there."
simplifies: The dictionary is the one in the text above; Python does all of this in one expression, here split into steps.
stage:
  nodes:
    r1: {at: [60, 140], icon: "🗂", label: r1}
    ifs: {at: [280, 140], icon: "☰", label: "interfaces (list)"}
    eth2: {at: [500, 50], icon: "🗂", label: "item [1]: eth2"}
    eth1: {at: [500, 240], icon: "🗂", label: "item [0]: eth1"}
  links: [r1-ifs, ifs-eth2, ifs-eth1]
tables:
  "the lookup":
    columns: [step, asks for, gets]
    rows: []
simulate:
  - caption: "r1 is a dictionary. [\"interfaces\"] asks it for the value under that name, and the answer is a list."
    send: [{from: r1, to: ifs, label: "[\"interfaces\"]", color: "#1c7ed6"}]
    tables: {"the lookup": {set: [["1", "\"interfaces\"", "a list of 2"]]}}
  - caption: "[1] asks the list for its item at position 1. Positions count from 0, so that is the second item, the eth2 dictionary."
    send: [{from: ifs, to: eth2, label: "[1]", color: "#1c7ed6"}]
    tables: {"the lookup": {set: [["2", "position 1", "the eth2 dictionary"]]}}
  - caption: "[\"address\"] asks that dictionary for its address: the string 10.0.1.0/31. The path is done."
    ports: {eth2:ifs: {text: "10.0.1.0/31", tone: ok}}
    tables: {"the lookup": {set: [["3", "\"address\"", "'10.0.1.0/31'"]]}}
  - caption: "Now r1[\"loopback\"]: r1 has no such name. Python stops the script with a KeyError traceback that names the missing key."
    send: [{from: r1, to: ifs, label: "[\"loopback\"]", color: "#c92a2a", drop: "KeyError"}]
    tables: {"the lookup": {set: [["4", "\"loopback\"", "KeyError: stops"]]}}
  - caption: "r1.get(\"loopback\") asks the same question politely and gets None, which the script can test for and report."
    ports: {eth2:ifs: null}
    tables: {"the lookup": {set: [["5", "get(\"loopback\")", "None: carry on"]]}}
```

```quiz
question: "In the r1 dictionary above, what does r1[\"interfaces\"][0][\"name\"] give?"
choices:
  - text: "\"eth1\", because list positions count from 0"
    correct: true
    why: "Position 0 is the first item in the list, the eth1 interface, and its name is \"eth1\"."
  - text: "\"eth2\", the second interface"
    why: "That would be position 1: Python counts from 0, so 0 is the first item."
  - text: "An error, because interfaces is a list and lists have no names"
    why: "The [0] picks the first item of the list first; that item is a dictionary, and dictionaries do have names."
```

## Libraries, packages and virtual environments

Nobody writes the code to speak SSH or to parse JSON from scratch. Python comes with a **standard
library** of modules (`json`, `sys`, `pathlib` and many more), and thousands of other packages can be
installed on top: in this module, Netmiko (log in to devices over SSH), Nornir (run a task on many
devices), ncclient (speak NETCONF, short for Network Configuration Protocol), requests (call web services),
PyYAML and Jinja2. The usual installer is `pip`, which downloads packages from the Python Package Index
(PyPI), the public collection of Python packages.

Installing a package for one project can break another project, or the operating system's own tools,
which are written in Python too. So Python has **virtual environments**. The Python documentation
describes each one as having "their own independent set of Python packages", built on top of an
existing Python and kept apart from its packages. A virtual environment is a folder: its own `python3`,
its own `pip`, its own installed packages. You don't have to "activate" it; the documentation says you
can run that folder's `python3` by its full path.

Debian, which the labs' controller runs, goes one step further. Its system Python carries a marker file,
`EXTERNALLY-MANAGED`, defined in Python Enhancement Proposal (PEP) 668. Installers such as `pip` must then
"neither install nor remove packages" in the system's Python by default, and point you to a virtual
environment instead. On a fresh Debian machine, `pip install` into the system Python is refused; that's
by design.

In this module's labs the controller, `ctl`, has a virtual environment already built at `/opt/pyite/venv`,
with every package the labs use installed when the lab image was built. Its `bin` folder is on the `PATH`,
so typing `python3` on `ctl` runs that environment's Python. Nothing is downloaded while a lab runs: the
labs have no internet connection, and they don't need one. At work you make your own environment with
`python3 -m venv <folder>`; `py-net-basics` shows the one in the lab and what is in it.

```show
title: Where a package goes
text: Two ways to install a package on a Debian machine, and the way the labs avoid installing at all.
simplifies: One package, Netmiko; pip's download and its dependencies are one arrow each.
stage:
  nodes:
    you: {at: [60, 140], icon: "👤", label: you}
    sys: {at: [320, 40], icon: "🔒", label: "system Python (/usr)"}
    venv: {at: [320, 240], icon: "📦", label: a virtual environment}
    pypi: {at: [580, 240], kind: cloud, label: PyPI}
  links: [you-sys, you-venv, venv-pypi]
tables:
  "where Netmiko is":
    columns: [Python, has Netmiko]
    rows:
      - [system, "no"]
simulate:
  - caption: pip install netmiko into the system Python. Debian's EXTERNALLY-MANAGED marker makes pip refuse, so the operating system's own Python stays as Debian built it.
    send: [{from: you, to: sys, label: "pip install netmiko", color: "#c92a2a", drop: "externally managed"}]
  - caption: python3 -m venv makes a new folder with its own python3 and pip. It starts with no extra packages.
    send: [{from: you, to: venv, label: "python3 -m venv", color: "#1c7ed6"}]
    tables: {"where Netmiko is": {set: [[venv, "no"]]}}
  - caption: That folder's pip installs Netmiko inside the folder, downloading it from the Python Package Index. The system Python is untouched.
    send: [{from: venv, to: pypi, label: "download", color: "#e8590c"}, {from: pypi, to: venv, label: "netmiko", color: "#c2255c", at: 0.6}]
    tables: {"where Netmiko is": {set: [[venv, "yes"]]}}
  - caption: "In the labs that download happened when the image was built. ctl's environment at /opt/pyite/venv already has every package, and a lab never reaches the internet."
    links: {venv:pypi: down}
    tables: {"where Netmiko is": {set: [["/opt/pyite/venv on ctl", "yes, built in"]]}}
```

```quiz
question: "On a fresh Debian server you run pip install netmiko and pip refuses with an \"externally-managed-environment\" message. What is the right fix?"
choices:
  - text: "Make a virtual environment for the project with python3 -m venv and install into that"
    correct: true
    why: "PEP 668 asks installers to leave the system Python alone and point you to a virtual environment, which keeps the project's packages apart from the operating system's."
  - text: "Run pip as root so it has permission"
    why: "The refusal isn't about permission: the marker file tells pip the system Python belongs to the operating system's package manager."
  - text: "Delete the EXTERNALLY-MANAGED file"
    why: "That removes the warning, not the risk: a package installed over Debian's own can break the system's Python tools."
```

## Structured data against screen-scraping

The first automation scripts did what a person does: log in, type a show command into the router's
Command-Line Interface (CLI), and cut values out of the text that comes back. That is **screen-scraping**.
The text was laid out for eyes, in columns that line up, so the script finds a value by its column or by a
pattern. It works until the text changes.

Here is a real example. On an FRRouting (FRR) 10.4 router, `r1`, with one BGP peer that is not up yet, the
summary for people reads (measured for this lesson; lines trimmed):

```text
r1# show bgp summary
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65002         0         0        0    0    0    never       Active        0 N/A
```

Look at the column `State/PfxRcd`. Its name says it holds one of two things: the peer's state while the
session is not up (`Active` here), or, once the session is up, the number of prefixes received from that
peer. A script that reads that column as "the state" works while every peer is down, and reports a number
as the state the day the peers come up. Nothing fails loudly. The script carries on with a wrong value.

Now the same question asked for a program. FRR prints JSON when you add the word `json` to the command:

```json
{
"ipv4Unicast":{
  "routerId":"10.255.0.1",
  "as":65001,
  "peers":{
    "10.0.1.1":{
      "remoteAs":65002,
      "state":"Active",
      "pfxRcd":0,
      "connectionsEstablished":0
    }
  }
}
}
```

Every value has a name. The state is under `state` and the prefix count is under `pfxRcd`, always, whether
the peer is up or not. A Python script turns this text into dictionaries with one call (`json.loads`) and
asks for `data["ipv4Unicast"]["peers"]["10.0.1.1"]["state"]`. Columns can move, headings can be renamed in
an upgrade, and the script doesn't care, because it never reads the layout. This is what `py-net-ssh` does:
log in with Netmiko, ask for JSON, read it with `json`, and compare it with what you expected. Asking for
the JSON form is the first habit of a network automation engineer.

The text above is trimmed and the JSON shows only the keys this lesson uses; the router prints more of
both. Where a device has no JSON form of a command, libraries exist that turn text into data with
templates of patterns. They work, and they are screen-scraping with better tools: someone still has to fix
the template when the text changes.

```show
title: The day the peers came up
text: The same two scripts read r1's BGP summary before and after its peer reaches Established.
simplifies: One peer and one value; what the router prints is trimmed to the column and keys the scripts read. The before and after lines were measured on FRR 10.4.1.
stage:
  nodes:
    scrape: {at: [60, 50], icon: "✂", label: text script}
    js: {at: [60, 240], icon: "🔑", label: JSON script}
    r1: {at: [460, 145], kind: router}
  links: [scrape-r1, js-r1]
tables:
  "what each script reports":
    columns: [moment, text script, JSON script]
    rows: []
simulate:
  - caption: Before. The peer is not up. The State/PfxRcd column holds Active, and the JSON has state Active.
    send: [{from: r1, to: scrape, label: "… never Active", color: "#c2255c"}, {from: r1, to: js, label: "state: Active", color: "#c2255c"}]
    tables: {"what each script reports": {set: [[before, Active, Active]]}}
  - caption: The session comes up. The Up/Down column shows how long it has been up, and the State/PfxRcd column now holds the count of prefixes received, 0 here, instead of a state.
    send: [{from: r1, to: scrape, label: "… 00:00:11 0", color: "#c2255c"}]
    tables: {"what each script reports": {set: [[after, "0 (a count, read as the state)", ""]]}}
  - caption: The JSON keeps each value under its own name. state is Established and pfxRcd is 0.
    send: [{from: r1, to: js, label: "state: Established", color: "#2b8a3e"}]
    tables: {"what each script reports": {set: [[after, "0 (a count, read as the state)", Established]]}}
  - caption: "The text script didn't crash. It reports a peer state of 0, which is the quiet way screen-scraping breaks. The JSON script is right before and after."
    ports: {r1:scrape: {text: wrong value, tone: bad}, r1:js: {text: right value, tone: ok}}
```

```quiz
question: "A router upgrade renames the text heading State/PfxRcd to State and adds a column before it. Which script still works?"
choices:
  - text: "The one that reads the JSON by key name, because it never looked at the text's layout"
    correct: true
    why: "Keys such as state are part of the data's shape; headings and column positions are only part of the picture for people."
  - text: "The screen-scraping one, because it reads the same column number"
    why: "A new column before it shifts every value one place, so the same column number now holds a different field."
  - text: "Neither: an upgrade always changes JSON keys too"
    why: "It can, and that would be a real change to the data, but layout changes for people don't touch the JSON keys."
```

## Where Python, Ansible and OpenTofu fit

Python is not the only automation tool, and it is not always the right one. The subject uses three, and
they answer different questions.

A **Python script** says *how*: do this, then this, then check that. You decide every step, so it can do
anything (read odd data, talk to a strange API, decide what to do next from what it found) and it does
only what you wrote. Python is **procedural** (also called imperative): a recipe.

An **Ansible playbook** says *what state* a set of machines should be in, task by task, in YAML. Ansible's
documentation says you "declare the desired state" and that when a system is already in it, "Ansible does
not change anything". It logs in over SSH, needs no software installed on the machines it manages, and comes
with modules that already know how to set a user, a package or a router setting without doing it twice.

An **OpenTofu configuration** says *what should exist*: in OpenTofu's words, its files "describe the end
state of your infrastructure". OpenTofu compares that with its **state**, its record of what it built last
time, shows a plan of what it will create, change or destroy, and only then applies it. It is
**declarative**: a description of the finished dish, not the recipe.

| | Python script | Ansible playbook | OpenTofu configuration |
|---|---|---|---|
| You write | every step | the state each task should reach | what should exist |
| Good at | reading and reporting, glue between systems, odd cases | configuring many servers and routers the same way | creating and tracking resources (Domain Name System (DNS) records, cloud networks, NetBox objects) |
| Remembers what it did | only what you save | no; it checks each time | yes, in its state |
| Built on | | Python, and runs Python modules on the target | providers, each a program that talks to one API |
| Taught in | this module | `auto-iac-inventory` to `auto-iac-roles` now; an Ansible module of this subject later | `auto-iac-tofu-basics`, `auto-iac-tofu-state` now; an OpenTofu module of this subject later |

The three work together. A Python script often reads the network and writes the data an Ansible playbook
or an OpenTofu configuration uses, or checks the result after they run. And knowing Python helps with
the other two: Ansible is written in Python, Ansible's templates are Jinja2 (the next lesson), and both
read the same dictionaries and lists.

```show
title: One job, three ways
text: "The job: every router has the right login banner. Watch what each tool asks of you."
simplifies: One router and one setting; logins, the playbook's other tasks and OpenTofu's provider are left out.
stage:
  nodes:
    py: {at: [60, 40], icon: "🐍", label: Python script}
    ans: {at: [60, 145], icon: "📋", label: Ansible playbook}
    tofu: {at: [60, 250], icon: "🏗", label: OpenTofu}
    r1: {at: [460, 145], kind: router}
  links: [py-r1, ans-r1, tofu-r1]
tables:
  "what you wrote":
    columns: [tool, you wrote]
    rows: []
simulate:
  - caption: "Python: you write each step. Read the banner, compare it with the right text, and set it only if it differs."
    send: [{from: py, to: r1, label: "read, compare, set", color: "#1c7ed6"}]
    tables: {"what you wrote": {set: [[Python, "the steps and the check"]]}}
  - caption: "Ansible: you write the state the task should reach. Its module reads the banner, finds it right, and reports ok, not changed."
    send: [{from: ans, to: r1, label: "banner should be X", color: "#1c7ed6"}, {from: r1, to: ans, label: "ok (no change)", color: "#2b8a3e", at: 0.7}]
    tables: {"what you wrote": {set: [[Ansible, "the wanted state"]]}}
  - caption: "OpenTofu: you write what should exist. It compares that with its state, plans no change, and applies nothing."
    send: [{from: tofu, to: r1, label: "plan: no changes", color: "#1c7ed6"}]
    tables: {"what you wrote": {set: [[OpenTofu, "what should exist; it keeps a record"]]}}
  - caption: "All three leave r1 right. The difference is who decides the steps: you in Python, the module in Ansible, OpenTofu's plan from its state."
```

```quiz
question: "Every morning you need a report of which BGP peers are down on every router, mailed to the team. Which tool fits best?"
choices:
  - text: "A Python script: the job is reading and reporting, not reaching a state"
    correct: true
    why: "There is nothing to configure; you read data, decide what counts as down and format a report, which is what a procedural script is good at."
  - text: "OpenTofu, because it keeps state"
    why: "OpenTofu's state records what it created; it isn't a tool for reading live protocol state and writing reports."
  - text: "An Ansible playbook, because it can log in to every router"
    why: "It can, and some teams do, but a playbook describes states to reach; a read-and-report job is simpler as a script."
```

## This subject and the Networking course's automation module

The Networking course has its own automation module, `automation`, written for a network engineer who
already knows routers. It drives SR Linux and FRR routers through their data models, and it already has a
series on Ansible and OpenTofu. This Automation subject starts earlier, from zero programming, and goes
further later (review, pipelines, a source of truth, testing changes before they ship).

Those labs are **optional background, not prerequisites**. Nothing in this module needs them, and nothing
here repeats them. Where an idea meets, the labs link across:

- `auto-yang`: the YANG data model behind a router's configuration. The NETCONF lab here
  (`py-net-netconf`) sends configuration shaped by the same kind of model.
- `auto-gnmi`: gNMI, the gRPC Network Management Interface, the other model-driven protocol, next to
  NETCONF. `py-net-netconf` links to it for the comparison.
- `auto-iac-inventory`, `auto-iac-templates`, `auto-iac-idempotence`, `auto-iac-roles`: Ansible against
  three FRR routers, with Jinja2 templates and a source of truth in YAML.
- `auto-iac-tofu-basics`, `auto-iac-tofu-state`, `auto-iac-pipeline`: OpenTofu's plan, apply and state, and
  a validate, apply and verify pipeline.

## Check your understanding

1. You are asked to collect the software version from 60 switches every week. Give two reasons to write a
   script instead of doing it by hand, and one thing the script must do that you would do without thinking.

   <details class="deeper"><summary>Answer</summary>

   It runs the same steps every week without misreading a screen, and a colleague can review it. It must
   check every answer itself: a switch that refuses the login or answers something unexpected has to be
   reported, because the script won't notice the way a person would.

   </details>

2. What is the difference between typing `python3` and typing `python3 inventory.py`?

   <details class="deeper"><summary>Answer</summary>

   With no file, the interpreter starts in interactive mode and runs each line you type at the `>>>`
   prompt. With a file, it reads and runs the whole script from top to bottom with nobody typing, and
   ends with an exit status.

   </details>

3. A router's facts are held as `r = {"hostname": "r2", "neighbors": [{"ip": "10.0.1.0", "up": True}]}`.
   Write the path to the first neighbor's address, and say what type `True` is.

   <details class="deeper"><summary>Answer</summary>

   `r["neighbors"][0]["ip"]`: the value under `neighbors` is a list, its item at position 0 is a
   dictionary, and its `ip` is `"10.0.1.0"`. `True` is a Boolean, a yes or no value.

   </details>

4. Why does a script that reads the JSON form of `show bgp summary` survive a software upgrade that a
   screen-scraping script doesn't?

   <details class="deeper"><summary>Answer</summary>

   The JSON script finds each value by its key, such as `state`, so a moved column or a renamed heading
   doesn't touch it. The scraping script finds values by their position in text meant for people, which
   is exactly what upgrades change.

   </details>

5. A team wants every new branch office's DNS records created, tracked, and removed when the office
   closes. Which of the three tools fits, and why?

   <details class="deeper"><summary>Answer</summary>

   OpenTofu: the job is to make things exist, keep a record of what was made, and remove them later. Its
   state is that record, and its plan shows what will change before it does.

   </details>

## Where you'll see this

- `py-reading-data-formats`: JSON, YAML and Jinja2, the formats scripts read and write, and their traps.
- `py-net-basics`: running Python in the lab's virtual environment; variables, lists, dictionaries, loops,
  `if`, functions, and a report file.
- `py-net-ssh`: logging in to FRR with Netmiko, asking for JSON instead of scraping text, and checking it.
- `py-net-api`: calling an HTTP API with `requests`: status codes, authentication and errors.
- `py-net-scale`: Nornir, one task on many devices at once, and a report that names the host that failed.
- `py-net-netconf`: NETCONF with ncclient: read the configuration, change a candidate, commit.
- `py-troubleshooting`: three tickets with hidden faults in scripts and their data.
- `bash-primer`: the `#!` line and exit statuses, the same for Python as for bash.
- `auto-iac-inventory` and `auto-iac-tofu-basics`: Ansible and OpenTofu, in the Networking course.

## Reference

- [The Python Tutorial, §2 Using the Python Interpreter](https://docs.python.org/3/tutorial/interpreter.html): interactive mode and the `>>>` primary prompt; "reads and executes a script from that file"; `python -c` and `python -m` (what a script is).
- [The Python Tutorial, §3 An Informal Introduction to Python and §5 Data Structures](https://docs.python.org/3/tutorial/introduction.html): strings, numbers, lists and indexes from 0, dictionaries (the shapes of data).
- [The Python Tutorial, §8 Errors and Exceptions](https://docs.python.org/3/tutorial/errors.html): syntax errors found before running, exceptions such as `KeyError` raised while running, tracebacks (what a script is, the shapes of data); exit status 1 after an unhandled exception measured with Python 3.13.5 on the labs' `pyite/auto` image, where `python3` is `/opt/pyite/venv/bin/python3`.
- [Python Standard Library: dict.get](https://docs.python.org/3/library/stdtypes.html#dict.get): returns a default (`None`) instead of raising `KeyError` (the shapes of data).
- [Python Standard Library: json](https://docs.python.org/3/library/json.html): `json.load` and `json.loads` (what a script is, structured data).
- [Python Standard Library: venv](https://docs.python.org/3/library/venv.html): "their own independent set of Python packages", isolation from the base Python, running the environment's Python by path without activating it (virtual environments).
- [PEP 668: Marking Python base environments as "externally managed"](https://peps.python.org/pep-0668/): the `EXTERNALLY-MANAGED` marker; installers "neither install nor remove packages" there by default and point to a virtual environment. The marker is present in `/usr/lib/python3.13` on the labs' Debian 13 image (measured).
- [Python Packaging User Guide: Installing packages](https://packaging.python.org/en/latest/tutorials/installing-packages/): `pip` and the Python Package Index (libraries).
- [FRR User Guide: BGP, Displaying BGP information](https://docs.frrouting.org/en/latest/bgp.html#displaying-bgp-information): `show bgp summary` and its `json` option. The text and JSON shown were measured on FRR 10.4.1 for this lesson (structured data).
- [Netmiko](https://github.com/ktbyers/netmiko): "Multi-vendor library to simplify Paramiko SSH connections to network devices" (libraries).
- [Nornir documentation](https://nornir.readthedocs.io/en/latest/): an automation framework written in Python, handling the inventory and dispatching tasks to devices (libraries).
- [ncclient](https://github.com/ncclient/ncclient): "Python library for NETCONF clients" (libraries).
- [RFC 6241: Network Configuration Protocol (NETCONF)](https://www.rfc-editor.org/rfc/rfc6241) (libraries, this subject and the automation module).
- [Ansible documentation: Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): SSH with existing credentials, no added software on managed machines, YAML playbooks, "declare the desired state", no change when already in that state (where each tool fits).
- [OpenTofu documentation: What is OpenTofu?](https://opentofu.org/docs/intro/): declarative files that "describe the end state of your infrastructure", the execution plan, the state file, providers (where each tool fits).
