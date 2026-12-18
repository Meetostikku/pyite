# Python basics: a script that reads the router list

## Before you start

- `py-primer`: why a script beats typing the same command on every router.
- `py-reading-data-formats`: what JavaScript Object Notation (JSON) looks like. This lab reads a JSON file, and Part 2 recaps the little you need.
- No Python yet. This lab starts from the first line.

## Scenario

You have joined a small network team. It looks after three routers that run today, `r1`, `r2` and `srl1`, and one more, `r4`, that is ordered but not installed yet. All of that is written down in one file, `/root/py/routers.json`, on the team's controller `ctl`. Over this series you will write Python on `ctl` that logs in to the routers, reads their state and changes it.

In this lab you don't touch a router yet. You learn enough Python to read the router list, make a decision about each router and write a small report. Every later lab uses exactly these pieces.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Linux (Debian 13) with Python 3.13 | the controller you write Python on | `eth1` `192.168.0.10/24` |
| `sw1` | Linux bridge | the management switch | — |
| `r1` | FRRouting (FRR) 10.4, AS65001 | router, loopback `10.255.0.1` | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, AS65002 | router, loopback `10.255.0.2` | `eth1` `192.168.0.2/24` |
| `srl1` | Nokia SR Linux 25.10, AS65003 | router, loopback `10.255.0.3` | `e1-1` `192.168.0.3/24` |

The three routers run the Border Gateway Protocol (BGP) with each other over the links `r1–r2` (`10.0.1.0/31`), `r2–srl1` (`10.0.2.0/31`) and `r1–srl1` (`10.0.3.0/31`). The management network `192.168.0.0/24` through `sw1` is separate and never routed, so `ctl` can always reach the routers' management ports.

Open a terminal on `ctl`. You are `root`, and your files live under `/root/py`.

**What's real here.** `ctl` is a container with the same Python 3.13 that Debian 13 ships, so everything you type behaves as on any Debian server. The animated cards are drawings of what Python does inside, not recordings.

## Concepts for this lab

### What Python is, and the two ways to run it

Python is a programming language, and `python3` is the program that runs it, called the **interpreter**. You give the interpreter Python code, it carries out each line in order, and it stops at the end or at the first error.

There are two ways to hand it code (Python tutorial, "Using the Python Interpreter"):

| Way | You type | Good for |
|---|---|---|
| interactive | `python3`, then one line at a time at the `>>>` prompt | trying something out: what does this give? |
| script | `python3 hello.py` | anything you want to run again: the file keeps the code |

The interactive mode is a read–evaluate–print loop: it reads a line, evaluates it, prints the result and waits for the next line. This lab calls it the **interactive prompt**, after its `>>>`. A script prints only what you ask it to print.

### Values, types and names

Everything Python works with is a **value**, and every value has a **type** that says what you can do with it. These five types are all this series needs:

| Type | Example | Used for |
|---|---|---|
| `str` (string) | `"r1"`, `"192.168.0.1"` | text: names, addresses, command output |
| `int` (integer) | `65001` | whole numbers: autonomous system (AS) numbers, counts |
| `bool` (Boolean) | `True`, `False` | yes or no |
| `list` | `["r2", "srl1"]` | several values in order |
| `dict` (dictionary) | `{"name": "r1", "asn": 65001}` | values looked up by a name, the **key** |

A **variable** is a name you give a value with `=`: after `asn = 65001`, the name `asn` means 65001. The value has the type; the name is only a label on it.

### Blocks are made by indentation

Python groups the lines that belong to a `for`, an `if` or a function by **indentation**: the line that opens the block ends with `:`, and every line of the block is indented by the same amount, four spaces by convention. The first line that is no longer indented ends the block. Other languages use braces for this; in Python the spaces are the syntax, so a wrong indent is an error (Python Language Reference, "Indentation").

## Part 1 — Talking to Python: the interactive prompt and a script file

### The idea

Before you can automate anything, you need to know how to give Python an instruction and see its answer. The interactive prompt answers one line at a time, which makes it the place to try things. A script file is the same code written down so it runs again tomorrow, unchanged.

```show
title: "One line at the >>> prompt, then the same line in a script"
text: "Step through what python3 does with your code in each mode."
simplifies: "The interpreter first compiles each line to bytecode and then runs it; the card draws both as one step."
stage:
  nodes:
    you: {at: [40, 130], icon: "⌨", label: "you"}
    py: {at: [300, 130], icon: "🐍", label: "python3"}
    screen: {at: [560, 130], icon: "🖥", label: "terminal"}
  links:
    - you-py
    - py-screen
simulate:
  - caption: "At the >>> prompt you type 2 + 3 at the >>> prompt and press Enter."
    send: [{from: you, to: py, label: "2 + 3", color: "#1c7ed6"}]
  - caption: "Python evaluates the expression and the prompt prints its value, 5, by itself. Then it shows >>> again and waits."
    send: [{from: py, to: screen, label: "5", color: "#2b8a3e"}]
  - caption: "In a script, python3 hello.py reads the whole file and runs it top to bottom. A bare 2 + 3 in a file prints nothing: only print() writes to the terminal."
    send: [{from: you, to: py, label: "python3 hello.py", color: "#1c7ed6"}]
  - caption: "The print() line sends its text to the terminal. At the end of the file python3 exits, and the shell prompt comes back."
    send: [{from: py, to: screen, label: "ctl runs Python 3.13.5", color: "#2b8a3e"}]
```

Start the interactive prompt and try a few lines. Type them one at a time; `exit()` leaves it.

```bash on:ctl
python3
```

```text
>>> 2 + 3
5
>>> name = "r1"
>>> name.upper()
'R1'
>>> type(65001)
<class 'int'>
>>> peers = ["r2", "srl1"]
>>> len(peers)
2
>>> exit()
```

| Line | What it shows |
|---|---|
| `2 + 3` | an expression: the prompt prints its value |
| `name = "r1"` | an assignment: it gives a value a name and prints nothing |
| `name.upper()` | a **method**, a function that belongs to a value: strings have `upper()`. The quotes in `'R1'` say the result is a string |
| `type(65001)` | asks a value for its type |
| `len(peers)` | `len()` counts the items in a list (or the characters in a string) |

**Predict.** A file that holds only the line `2 + 3` is run with `python3`. What does the terminal show?

**Task 1.** Write your first script, `/root/py/basics/hello.py`, and run it:

```bash on:ctl
cd /root/py/basics
cat > hello.py <<'EOF'
# hello.py: the first script. It says which Python runs it.
import platform

version = platform.python_version()
print("ctl runs Python", version)
EOF
python3 hello.py
```

The `cat > hello.py <<'EOF'` line writes everything up to the line `EOF` into the file, exactly as typed. You can also write the file with `nano hello.py` (save with Ctrl+O, leave with Ctrl+X).

| Line | What it does |
|---|---|
| `# hello.py: …` | a **comment**: Python ignores everything after `#` on a line |
| `import platform` | loads the `platform` module from Python's standard library, the modules that come with every Python |
| `version = platform.python_version()` | calls the module's `python_version()` function, which returns the version as a string, and names it `version` |
| `print("ctl runs Python", version)` | prints its arguments on one line, with a space between them |

### What happened

```text
ctl runs Python 3.13.5
```

`python3` read `hello.py` from the top. `import` made the module's functions available, the call returned `"3.13.5"`, and `print()` joined the two strings with a space. Then the file ended and Python exited with status 0, "success", which the shell sees as `$?`.

The answer to the Predict: nothing. In a script, `2 + 3` is computed and thrown away; only the interactive prompt prints values by itself. That is the main difference between the two modes, and the reason scripts call `print()`.

```quiz
question: "At the interactive prompt, name.upper() shows 'R1'. The same line in a script shows nothing. Why?"
choices:
  - text: "The interactive prompt prints the value of every expression you type; a script only prints what print() is given"
    correct: true
    why: "Print is the third step of its read–evaluate–print loop. A script has no such step, so a result nobody prints is just discarded."
  - text: "Methods don't work in scripts"
    why: "They work the same way; the result is computed, it just isn't shown."
  - text: "A script needs import string before it can use upper()"
    why: "upper() belongs to every string value; nothing has to be imported."
```

## Part 2 — Lists, dictionaries and a JSON file

### The idea

The team's router list is a text file in JSON. To use it, a script needs the text turned into Python values it can loop over and look into. The `json` module does exactly that: `json.load()` reads JSON text and returns lists and dictionaries (Python docs, `json`).

### How JSON maps onto Python

JSON, defined in Request for Comments (RFC) 8259, has objects in braces, arrays in brackets, strings, numbers, `true`, `false` and `null`. Each becomes one Python type:

| JSON | Python | In routers.json |
|---|---|---|
| object `{ "k": v }` | `dict` | each router |
| array `[ … ]` | `list` | `"routers"`, `"peers"` |
| string `"r1"` | `str` | names, addresses |
| number `65001` | `int` | AS numbers |
| `true` / `false` / `null` | `True` / `False` / `None` | (none here) |

Look at the file first:

```bash on:ctl
cat /root/py/routers.json
```

```text
{
  "site": "lab",
  "routers": [
    {"name": "r1", "platform": "frr", "mgmt_ip": "192.168.0.1", "asn": 65001, "status": "installed", "peers": ["r2", "srl1"]},
    {"name": "r2", "platform": "frr", "mgmt_ip": "192.168.0.2", "asn": 65002, "status": "installed", "peers": ["r1", "srl1"]},
    {"name": "srl1", "platform": "srlinux", "mgmt_ip": "192.168.0.3", "asn": 65003, "status": "installed", "peers": ["r1", "r2"]},
    {"name": "r4", "platform": "frr", "mgmt_ip": "192.168.0.4", "asn": 65004, "status": "planned", "peers": []}
  ]
}
```

So the whole file is one dictionary. Its key `"routers"` holds a list, and each item of that list is a dictionary about one router. You reach a value by naming the keys and positions on the way, from the outside in: `data["routers"][0]["name"]` is "the routers, the first one (positions count from 0), its name".

```show
title: "From the file to one value"
text: "Step through json.load() and the lookups that reach r1's first peer."
simplifies: "json.load reads the whole file at once; the card shows only the parts the lookups pass through."
stage:
  nodes:
    file: {at: [40, 130], icon: "📄", label: "routers.json"}
    load: {at: [290, 130], icon: "⚙", label: "json.load()"}
    data: {at: [540, 130], icon: "🗂", label: "data (dict)"}
  links:
    - file-load
    - load-data
tables:
  "the lookup so far":
    columns: [expression, value]
    rows: []
simulate:
  - caption: "open() gives Python the file, and json.load() reads its text and builds the values: one dict for the whole file."
    send: [{from: file, to: load, label: "JSON text", color: "#1c7ed6"}, {from: load, to: data, label: "dict", color: "#2b8a3e", at: 0.7}]
  - caption: "data[\"routers\"] looks up the key routers and gives its value, a list of four dicts."
    tables: {"the lookup so far": {set: [["data[\"routers\"]", "list of 4 dicts"]]}}
  - caption: "[0] takes the first item of that list: r1's dict. Positions start at 0, so r4 is [3]."
    tables: {"the lookup so far": {set: [["…[0]", "r1's dict"]]}}
  - caption: "[\"peers\"][0] goes two steps further: r1's list of peers, then its first item, the string r2."
    tables: {"the lookup so far": {set: [["…[\"peers\"][0]", "\"r2\""]]}}
```

Try the lookups at the interactive prompt:

```text
>>> import json
>>> with open("/root/py/routers.json") as f:
...     data = json.load(f)
...
>>> type(data)
<class 'dict'>
>>> data["routers"][0]["name"]
'r1'
>>> data["routers"][0]["peers"][0]
'r2'
>>> len(data["routers"])
4
```

| Line | What it does |
|---|---|
| `with open(PATH) as f:` | opens the file for reading and names it `f`; when the indented block ends, `with` closes the file again, even after an error |
| `    data = json.load(f)` | indented, so it is inside the `with` block. At the interactive prompt, a line ending with `:` gives the `...` prompt, and an empty line ends the block |
| `data["routers"]` | a dictionary lookup by key; a key that isn't there is a `KeyError` |
| `[0]` | a list lookup by position, counting from 0 |

### A loop

A `for` loop runs its indented block once for each item of a list, with a name standing for the current item (Python tutorial, "for Statements"). `for router in data["routers"]:` runs four times: `router` is r1's dict, then r2's, then srl1's, then r4's.

**Predict.** The loop below prints `router["name"]` and `router["mgmt_ip"]`. Which router's line comes first, and why?

**Task 2.** Write `/root/py/basics/inventory.py`, which prints one line per router. The code below prints the name and the management address. **Add the platform yourself** as the third item on each line, so the first line reads `r1 192.168.0.1 frr`:

```bash on:ctl
cd /root/py/basics
cat > inventory.py <<'EOF'
# inventory.py: read the routers file and print one line per router
import json

with open("/root/py/routers.json") as f:
    data = json.load(f)

for router in data["routers"]:
    print(router["name"], router["mgmt_ip"])
EOF
nano inventory.py
python3 inventory.py
```

`nano` opens the file so you can change the `print()` line; save with Ctrl+O and Enter, leave with Ctrl+X. Then `python3 inventory.py` runs your version.

### What happened

```text
r1 192.168.0.1 frr
r2 192.168.0.2 frr
srl1 192.168.0.3 srlinux
r4 192.168.0.4 frr
```

The lines come out in the file's order, because a JSON array is an ordered list and `json.load()` keeps that order: r1 first. A dictionary keeps its keys in the order they were written too (since Python 3.7), but you look into a dict by key, never by position.

The loop body ran four times with the same code, which is the whole point: a fifth router in the file gets its line without any change to the script. Had you written `router["platfrom"]`, Python would have stopped at r1 with `KeyError: 'platfrom'` and printed a **traceback**, the list of lines it was in when it failed, last line first to read.

```quiz
question: "data[\"routers\"][3][\"peers\"] is r4's list of peers. What does len() of it give, and why?"
choices:
  - text: "0, because r4's peers list in the file is empty: []"
    correct: true
    why: "An empty JSON array becomes an empty Python list, and len() of an empty list is 0."
  - text: "An error, because r4 is only planned"
    why: "Python doesn't know what planned means; it only reads the values. The key is there and holds an empty list."
  - text: "4, because index 3 is the fourth router"
    why: "[3] picks the fourth router; len() then counts that router's peers, not the routers."
```

## Part 3 — Decisions, functions and a report file

### The idea

A report is more than a list: for each router the script decides something. r4 isn't installed, so there is nothing to check yet; a router with fewer than two BGP peers in this triangle is missing a session. `if` makes the decision, a **function** gives the decision a name so it can be reused and tested on its own, and writing to a file keeps the result after the script ends.

### How if, functions and files work

`if` runs its block only when its condition is true; `elif` ("else if") is tried next, and `else` catches the rest. Only the first true branch runs (Python tutorial, "if Statements"). Conditions compare values: `!=` is "not equal", `<` "less than".

`def check_router(router):` defines a function: a block that runs when it is called, with `router` standing for whatever value the caller passes in. `return` hands one value back to the caller and ends the function (Python tutorial, "Defining Functions"). The text between triple quotes right under `def` is its **docstring**, a description that `help(check_router)` shows.

An **f-string**, a string with `f` before the quote, puts values into text: in `f"{name} OK"`, `{name}` is replaced by the value of `name`. `", ".join(peers)` joins a list of strings with a comma and a space between them.

`open(PATH, "w")` opens a file for **w**riting, emptying it first, and `write()` writes exactly the text it is given: a line ends only where you put `"\n"`, the newline character (Python tutorial, "Reading and Writing Files").

```show
title: "check_router() decides, the loop collects"
text: "Step through the report loop over the four routers."
simplifies: "Each call is drawn as one round trip; the card leaves out the lines that build the text."
stage:
  nodes:
    loop: {at: [40, 130], icon: "🔁", label: "for router in …"}
    fn: {at: [300, 40], icon: "⚙", label: "check_router()"}
    file: {at: [560, 130], icon: "📝", label: "report.txt"}
  links:
    - loop-fn
    - {loop-file: write}
tables:
  "lines":
    columns: [router, line]
    rows: []
simulate:
  - caption: "r1 is installed and has two peers, so the first if is false, the elif is false, and else returns the OK line."
    send: [{from: loop, to: fn, label: "r1's dict", color: "#1c7ed6"}, {from: fn, to: loop, label: "r1 OK …", color: "#2b8a3e", at: 0.7}]
    tables: {"lines": {set: [[r1, "OK 2 BGP peers"]]}}
  - caption: "r2 and srl1 take the same path: installed, two peers, OK."
    send: [{from: loop, to: fn, label: "r2, srl1", color: "#1c7ed6"}, {from: fn, to: loop, label: "OK, OK", color: "#2b8a3e", at: 0.7}]
    tables: {"lines": {set: [[r2, "OK 2 BGP peers"], [srl1, "OK 2 BGP peers"]]}}
  - caption: "r4's status is planned, so the very first condition is true and return ends the function there. The peer count is never looked at."
    send: [{from: loop, to: fn, label: "r4's dict", color: "#1c7ed6"}, {from: fn, to: loop, label: "r4 SKIP …", color: "#e8590c", at: 0.7}]
    tables: {"lines": {set: [[r4, "SKIP status is planned"]]}}
  - caption: "After the loop, the script opens report.txt for writing and writes the four lines, each with a newline at its end."
    send: [{from: loop, to: file, label: "4 lines", color: "#2b8a3e"}]
```

**Predict.** No router in the file has fewer than two peers, yet the function has a `WARN` branch. Which router would reach it if you deleted one name from its `peers` list, and which never could?

**Task 3.** Write `/root/py/basics/report.py` and run it, then read the report:

```bash on:ctl
cd /root/py/basics
cat > report.py <<'EOF'
# report.py: check every router in routers.json and write a report file
import json


def check_router(router):
    """Return one report line about one router."""
    name = router["name"]
    peers = router["peers"]
    if router["status"] != "installed":
        return f"{name} SKIP status is {router['status']}"
    elif len(peers) < 2:
        return f"{name} WARN only {len(peers)} BGP peer"
    else:
        return f"{name} OK {len(peers)} BGP peers: {', '.join(peers)}"


with open("/root/py/routers.json") as f:
    data = json.load(f)

lines = []
for router in data["routers"]:
    lines.append(check_router(router))

with open("/root/py/basics/report.txt", "w") as out:
    for line in lines:
        out.write(line + "\n")

print("wrote", len(lines), "lines to report.txt")
EOF
python3 report.py
cat report.txt
```

| Lines | What they do |
|---|---|
| `def check_router(router):` … | the function: one router's dict in, one line of text out |
| `if … != "installed":` | the first test; inside an f-string in double quotes, the key is written in single quotes: `router['status']` |
| `elif len(peers) < 2:` | tried only when the router is installed |
| `lines = []` | an empty list to collect the results |
| `lines.append(check_router(router))` | calls the function and adds what it returns to the end of the list |
| `with open(…, "w") as out:` | opens the report for writing; `out.write(line + "\n")` writes one line and its newline |

### What happened

```text
wrote 4 lines to report.txt
r1 OK 2 BGP peers: r2, srl1
r2 OK 2 BGP peers: r1, srl1
srl1 OK 2 BGP peers: r1, r2
r4 SKIP status is planned
```

The first line is the script's own `print()`; the other four are the file. For r4 the first condition was already true, so `return` ended the function before the peer count was looked at: the order of the branches is part of the logic. That answers the Predict too: any installed router reaches `WARN` once its list is shorter than two, but r4 never can, because the status test comes first.

The decision now lives in one named place. A later lab can call `check_router()` again, and when the team's rule changes (three peers, say), you change one line.

**What if.** Make the mistake on purpose: edit `/root/py/routers.json` with `nano`, delete `"srl1"` from r2's peers (with its comma), and run `python3 report.py` again. r2's line turns into `r2 WARN only 1 BGP peer`. Put the name back afterwards and run the script once more, so the report is right again.

```quiz
question: "report.py runs a second time. What happens to the four lines report.txt held from the first run?"
choices:
  - text: "They are replaced: opening the file with \"w\" empties it first"
    correct: true
    why: "Mode w truncates the file; the new run writes its four lines into an empty file."
  - text: "The new lines are added after them, so the file has eight lines"
    why: "That is what mode \"a\" (append) does, not \"w\"."
  - text: "Python refuses, because the file already exists"
    why: "Mode \"x\" refuses an existing file; \"w\" overwrites it."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check py-net-basics
```

## Security lens

- `/root/py/secrets.json` holds the routers' logins for the next labs. It is readable only by root (`ls -l /root/py` shows `-rw-------`), and scripts read it instead of having passwords typed into them, so a script can be shared without its secrets.
- Never print a whole secrets dictionary while debugging: anything printed ends up in terminal scrollback, logs and screenshots.
- `json.load()` only builds data. Never turn a file into code with `eval()` or `exec()`, which would run whatever someone wrote into it.
- A script runs with your rights, here root's. Read a script you were given before you run it, as you just read every line of yours.

## Further consideration

1. `routers.json` is now the team's record of what should exist. Who should be allowed to change it, and how would you notice a wrong change before a script acts on it?
2. `check_router()` returns text. What would change if it returned a dictionary instead (`{"name": …, "verdict": …}`), and which later uses would that make easier?

## Reference

- [Python tutorial, Using the Python Interpreter](https://docs.python.org/3/tutorial/interpreter.html): interactive mode and running a script (Part 1)
- [Python tutorial, An Informal Introduction to Python](https://docs.python.org/3/tutorial/introduction.html): numbers, strings, lists at the interactive prompt (Part 1)
- [Python Language Reference, Indentation](https://docs.python.org/3/reference/lexical_analysis.html#indentation): blocks by indentation (Concepts)
- [`platform.python_version()`](https://docs.python.org/3/library/platform.html#platform.python_version): the version string (Task 1)
- [Python tutorial, Data Structures](https://docs.python.org/3/tutorial/datastructures.html): lists, `append()`, dictionaries (Part 2, Part 3)
- [`json` module](https://docs.python.org/3/library/json.html): `json.load()` and the JSON-to-Python conversion table (Part 2)
- [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259): the JSON format (Part 2)
- [Python tutorial, More Control Flow Tools](https://docs.python.org/3/tutorial/controlflow.html): `for`, `if`/`elif`/`else`, defining functions, docstrings (Part 2, Part 3)
- [Python tutorial, Input and Output](https://docs.python.org/3/tutorial/inputoutput.html): f-strings, `open()` modes, `write()` (Part 3)
- [Python built-in functions, `open()`](https://docs.python.org/3/library/functions.html#open): modes `w`, `a` and `x` (Part 3 quiz)
