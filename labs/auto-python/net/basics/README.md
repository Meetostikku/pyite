# Python basics: a script that reads the router list

## Introduction

**What this lab is about.** Before a script can log in to a router, it has to know which routers
exist and what each should look like. A network team keeps those facts in files, so the first job of
any automation script is to read a file, make a decision about each router and write down the result.
This lab teaches the Python for that, from the first line: the interactive prompt, a script file, lists
and dictionaries, `for`, `if`, functions and a report file.

**Where it came from.** `py-primer` tells how Python began, as a 1989 holiday project to bridge the gap
between C and the shell. This lab's own piece of history is the style its code follows. PEP 8, Python's
style guide (PEP is short for Python Enhancement Proposal), was created on 5 July 2001, and its authors
are listed as Guido van Rossum, Barry Warsaw and Alyssa Coghlan ([PEP 8](https://peps.python.org/pep-0008/)).
Concepts says what it asks for, and why.

**Where it's used today.** The pieces you learn here are what Python's networking libraries are built
from. Python's own site lists Requests, "a powerful HTTP client library" for the Hypertext Transfer
Protocol (HTTP), and Paramiko, which implements
the second version of the Secure Shell (SSH) protocol, among the libraries in the Python Package Index
([Applications for Python](https://www.python.org/about/apps/)). Netmiko, which `py-net-ssh` uses, is built
on Paramiko ([Netmiko](https://github.com/ktbyers/netmiko)), and `py-net-api` calls a router's
application programming interface (API) with requests.

**Where this lab fits.** This is the first lab of the "Python for network automation" series and the
first hands-on lesson of the `auto-python` module, after the readings `py-primer` and
`py-reading-data-formats`. It doesn't touch a router yet. Every later lab uses its pieces:
`py-net-ssh` logs in to the routers over SSH, then `py-net-api`, `py-net-scale` and `py-net-netconf`
follow.

## Before you start

- `py-primer`: why a script beats typing the same command on every router.
- `py-reading-data-formats`: what JavaScript Object Notation (JSON) looks like. This lab reads a JSON file, and Part 2 recaps the little you need.
- No Python yet. This lab starts from the first line.

You should be able to use a Linux shell: change folder, list files and edit a text file. You don't need to know how the routers work, because here they are only entries in a file.

## Scenario

You have joined a small network team. It looks after three routers that run today, `r1`, `r2` and `srl1`, and one more, `r4`, that is ordered but not installed yet. All of that is written down in one file, `/root/py/routers.json`, on the team's controller `ctl`. Over this series you will write Python on `ctl` that logs in to the routers, reads their state and changes it.

In this lab you don't touch a router yet. You learn enough Python to read the router list, make a decision about each router and write a small report. Every later lab uses exactly these pieces.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Linux (Debian 13) with Python 3.13 | the controller you write Python on | `eth1` `192.168.0.10/24` |
| `sw1` | Linux bridge | the management switch | — |
| `r1` | FRRouting (FRR) 10.4, autonomous system (AS) 65001 | router, loopback `10.255.0.1` | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, AS65002 | router, loopback `10.255.0.2` | `eth1` `192.168.0.2/24` |
| `srl1` | Nokia SR Linux 25.10, AS65003 | router, loopback `10.255.0.3` | `e1-1` `192.168.0.3/24` |

The three routers run the Border Gateway Protocol (BGP) with each other over the links `r1–r2` (`10.0.1.0/31`), `r2–srl1` (`10.0.2.0/31`) and `r1–srl1` (`10.0.3.0/31`). The management network `192.168.0.0/24` through `sw1` is separate and never routed, so `ctl` can always reach the routers' management ports.

Open a terminal on `ctl`. You are `root`, and your files live under `/root/py`.

**What's real here.** `ctl` is a container with the same Python 3.13 that Debian 13 ships, so everything you type behaves as on any Debian server. The step-through cards show this lab's real output on `ctl`, one part at a time.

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

Why both a list and a dictionary? They answer different questions. A list answers "what is the third one?"; a dictionary answers "what is the value for this key?".

CPython, the standard Python, builds its dictionaries as resizable hash tables, and Python's Design and History Frequently Asked Questions (FAQ) page says that choice gives better performance than B-trees, under most circumstances, for lookup, "the most common operation by far" ([Python Design and History FAQ](https://docs.python.org/3/faq/design.html#how-are-dictionaries-implemented-in-cpython)). In routers.json each router is a dictionary, so a script asks for its AS number by the key name, not by its position.

A **variable** is a name you give a value with `=`: after `asn = 65001`, the name `asn` means 65001. The value has the type; the name is only a label on it.

### Blocks are made by indentation

Python groups the lines that belong to a `for`, an `if` or a function by **indentation**: the line that opens the block ends with `:`, and every line of the block is indented by the same amount, four spaces by convention. The first line that is no longer indented ends the block. Other languages use braces for this; in Python the spaces are the syntax, so a wrong indent is an error (Python Language Reference, "Indentation").

Why make spaces matter? Python's design FAQ gives the reason: with no begin and end brackets, "there cannot be a disagreement between grouping perceived by the parser and the human reader". Its example is a C fragment in which two lines are indented under an if, but only the first belongs to it, and even experienced C programmers sometimes stare at it wondering why the second line always runs. Python's answer is to make the layout you see the grouping the interpreter uses. The FAQ adds that Python is much less prone to coding-style conflicts over where to put braces, and saves the lines they take up ([Python Design and History FAQ](https://docs.python.org/3/faq/design.html#why-does-python-use-indentation-for-grouping-of-statements)).

The four spaces come from Python Enhancement Proposal (PEP) 8, Python's style guide: "Use 4 spaces per indentation level." It prefers spaces to tabs, and notes that Python disallows mixing the two for indentation. It explains why a style guide matters at all with "one of Guido's key insights" (Guido van Rossum, who created Python): code is read much more often than it is written ([PEP 8](https://peps.python.org/pep-0008/)). A script you write today will be read by a teammate at 2 a.m. during an outage, so that insight is worth keeping.

## Part 1 — Talking to Python: the interactive prompt and a script file

### The idea

Before you can automate anything, you need to know how to give Python an instruction and see its answer. The interactive prompt answers one line at a time, which makes it the place to try things. A script file is the same code written down so it runs again tomorrow, unchanged.

```show
title: "One line at the >>> prompt, then the same line in a script"
text: "The same python3 in its two modes: the interactive prompt prints every value by itself, a script prints only what print() is given."
simplifies: "Python's start-up banner is left out, and the interactive lines are the ones from Part 1, a few at a time."
scene: {type: terminal, host: "root@ctl: /root/py/basics", prompt: "#", from: "py-net-basics, Python 3.13.5 on ctl"}
simulate:
  - caption: "python3 with no file starts the interactive prompt, >>>. You type 2 + 3 and press Enter; the prompt works out the value and prints it, 5, without being asked."
    run:
      cmd: python3
      out: |
        >>> 2 + 3
        5
      hl: {"5": ok}
  - caption: "An assignment gives a value a name and prints nothing. Calling the string's upper() method gives a new value, and the quotes in 'R1' say it is a string."
    run:
      out: |
        >>> name = "r1"
        >>> name.upper()
        'R1'
      hl: {"'R1'": ok}
  - caption: "type() asks a value what kind it is: 65001 is a whole number, an int. len() counts the items in a list. exit() leaves the prompt."
    run:
      out: |
        >>> type(65001)
        <class 'int'>
        >>> peers = ["r2", "srl1"]
        >>> len(peers)
        2
        >>> exit()
      hl: {"<class 'int'>": info}
  - caption: "A script is the same code kept in a file. python3 hello.py runs it top to bottom, and only its print() line reaches the terminal. Then Python exits and the shell prompt comes back."
    run:
      cmd: python3 hello.py
      out: ctl runs Python 3.13.5
      hl: {"3.13.5": ok}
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
text: "routers.json as Python holds it after json.load(), and the lookups that walk into it from the outside in."
simplifies: "Only r1 is opened up; r2, srl1 and r4 hold the same keys. site and every router's platform, mgmt_ip, asn and status are left out of the tree."
scene:
  - type: tree
    nodes:
      - {id: data, label: "data: the file (dict)"}
      - {id: site, parent: data, label: "\"site\": \"lab\""}
      - {id: routers, parent: data, label: "\"routers\": a list"}
      - {id: r0, parent: routers, label: "[0] r1 (dict)"}
      - {id: r0name, parent: r0, label: "\"name\": \"r1\""}
      - {id: r0peers, parent: r0, label: "\"peers\": a list"}
      - {id: r0p0, parent: r0peers, label: "[0] \"r2\""}
      - {id: r0p1, parent: r0peers, label: "[1] \"srl1\""}
      - {id: r1, parent: routers, label: "[1] r2 (dict)"}
      - {id: r2, parent: routers, label: "[2] srl1 (dict)"}
      - {id: r3, parent: routers, label: "[3] r4 (dict)"}
  - {type: terminal, host: "root@ctl: /root/py", prompt: "#", from: "py-net-basics, Python 3.13.5 on ctl"}
simulate:
  - caption: "json.load() reads the whole file and builds one dictionary from it: braces become a dict, brackets a list."
    run:
      cmd: python3
      out: |
        >>> import json
        >>> with open("/root/py/routers.json") as f:
        ...     data = json.load(f)
        ...
        >>> type(data)
        <class 'dict'>
      hl: {"<class 'dict'>": ok}
    mark: {data: {text: dict, tone: info}}
  - caption: "data[\"routers\"] looks up a key and gives its value, a list. [0] takes the list's first item, r1's dictionary: positions count from 0. [\"name\"] is one more key."
    run:
      out: |
        >>> data["routers"][0]["name"]
        'r1'
      hl: {"'r1'": ok}
    mark: {routers: {text: "[\"routers\"]", tone: info}, r0: {text: "[0]", tone: info}, r0name: {text: "'r1'", tone: ok}}
  - caption: "Two more steps reach a peer: r1's \"peers\" list, then its first item, the string r2."
    run:
      out: |
        >>> data["routers"][0]["peers"][0]
        'r2'
      hl: {"'r2'": ok}
    mark: {r0name: null, r0peers: {text: "[\"peers\"]", tone: info}, r0p0: {text: "'r2'", tone: ok}}
  - caption: "len() of the routers list counts its items: four routers, so the last one, r4, is at position [3]."
    run:
      out: |
        >>> len(data["routers"])
        4
      hl: {"4": ok}
    mark: {r0: null, r0peers: null, r0p0: null, routers: {text: "4 items", tone: ok}, r3: {text: "last: [3]", tone: info}}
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

A report is more than a list: for each router the script decides something. r4 isn't installed, so there is nothing to check yet; a router with fewer than two BGP peers (the routers it runs BGP with) in this triangle is missing a session. `if` makes the decision, a **function** gives the decision a name so it can be reused and tested on its own, and writing to a file keeps the result after the script ends.

### How if, functions and files work

`if` runs its block only when its condition is true; `elif` ("else if") is tried next, and `else` catches the rest. Only the first true branch runs (Python tutorial, "if Statements"). Conditions compare values: `!=` is "not equal", `<` "less than".

`def check_router(router):` defines a function: a block that runs when it is called, with `router` standing for whatever value the caller passes in. `return` hands one value back to the caller and ends the function (Python tutorial, "Defining Functions"). The text between triple quotes right under `def` is its **docstring**, a description that `help(check_router)` shows.

An **f-string**, a string with `f` before the quote, puts values into text: in `f"{name} OK"`, `{name}` is replaced by the value of `name`. `", ".join(peers)` joins a list of strings with a comma and a space between them.

`open(PATH, "w")` opens a file for **w**riting, emptying it first, and `write()` writes exactly the text it is given: a line ends only where you put `"\n"`, the newline character (Python tutorial, "Reading and Writing Files").

```show
title: "check_router() decides, the loop collects"
text: "Each router's dictionary goes through the same if / elif / else. Only the first test that is true runs, and its return ends the function."
simplifies: "The lines that build each text are left out; the last step is the What if below, with srl1 taken out of r2's peers, its output trimmed to r2's line."
scene:
  - type: lanes
    lanes: [r1, r2, srl1, r4]
    slots: [{skip: "if: not installed?"}, {warn: "elif: under 2 peers?"}, {ok: "else: OK"}]
  - {type: terminal, host: "root@ctl: /root/py/basics", prompt: "#", from: "py-net-basics, Python 3.13.5 on ctl"}
simulate:
  - caption: "r1 is installed, so the first test is false. It has two peers, so the elif is false too, and else returns the OK line."
    pins: {now: ok}
    mark: {r1.skip: {text: "no: installed", tone: muted}, r1.warn: {text: "no: 2 peers", tone: muted}, r1.ok: {text: "OK 2 BGP peers", tone: ok}}
  - caption: "r2 and srl1 take the same path: installed, two peers each, OK."
    mark:
      r2.skip: {text: "no: installed", tone: muted}
      r2.warn: {text: "no: 2 peers", tone: muted}
      r2.ok: {text: "OK 2 BGP peers", tone: ok}
      srl1.skip: {text: "no: installed", tone: muted}
      srl1.warn: {text: "no: 2 peers", tone: muted}
      srl1.ok: {text: "OK 2 BGP peers", tone: ok}
  - caption: "r4's status is planned, so the very first test is true and return ends the function there. Its peers are never counted."
    pins: {now: skip}
    mark: {r4.skip: {text: "yes: planned → SKIP", tone: warn}, r4.warn: {text: "never asked", tone: muted}, r4.ok: {text: "never asked", tone: muted}}
  - caption: "After the loop the script writes the four lines to report.txt and prints how many it wrote. cat shows the file: one line per router, in the file's order."
    pins: {now: null}
    run:
      cmd: python3 report.py; cat report.txt
      out: |
        wrote 4 lines to report.txt
        r1 OK 2 BGP peers: r2, srl1
        r2 OK 2 BGP peers: r1, srl1
        srl1 OK 2 BGP peers: r1, r2
        r4 SKIP status is planned
      hl: {"r4 SKIP status is planned": warn}
  - caption: "What if r2 lists only one peer? It is still installed, so it gets past the first test, and the elif catches it: WARN."
    pins: {now: warn}
    mark: {r2.warn: {text: "yes: 1 peer → WARN", tone: bad}, r2.ok: {text: "never asked", tone: muted}}
    run:
      cmd: python3 report.py; cat report.txt
      out: r2 WARN only 1 BGP peer
      hl: {"r2 WARN only 1 BGP peer": bad}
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

## Summary

- The interpreter runs Python in two ways. The interactive prompt prints the value of each line; a script prints only what you ask it to print, and it runs again tomorrow unchanged.
- Every value has a type, and a variable is a name for a value. A list finds a value by its position, counting from 0; a dictionary finds it by its key.
- Indentation is the syntax that groups lines into a block, so a wrong indent is an error.
- Loading a JSON file gives ordinary dictionaries and lists, and you reach one value by naming the keys and positions from the outside in.
- You wrote a loop that prints one line per router. A new router in the file gets its line without any change to the script.
- You put the decision about each router into a function. The order of its tests matters: a router that isn't installed never reaches the test on its number of peers.
- You wrote the results to a file. Opening a file for writing empties it first, and a line ends only where the script writes a newline.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Interpreter | the program that runs Python code | What Python is, and the two ways to run it |
| Interactive prompt | the mode that reads one line, evaluates it, prints the result and waits for the next | What Python is, and the two ways to run it |
| Type | what a value is, which says what you can do with it | Values, types and names |
| Variable | a name you give a value | Values, types and names |
| Dictionary | values looked up by a name, the key | Values, types and names |
| Block | the lines that belong to a loop, a test or a function, grouped by indentation | Blocks are made by indentation |
| Method | a function that belongs to a value | Part 1 — Talking to Python: the interactive prompt and a script file |
| Loop | a block that runs once for each item of a list | Part 2 — Lists, dictionaries and a JSON file |
| Traceback | the list of lines Python was in when it failed, last line first to read | Part 2 — Lists, dictionaries and a JSON file |
| Function | a named block that runs when it is called and can return a value | Part 3 — Decisions, functions and a report file |
| F-string | a string with an f before the quote, which puts values into text | Part 3 — Decisions, functions and a report file |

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
- [Python Design and History FAQ](https://docs.python.org/3/faq/design.html): "Why does Python use indentation for grouping of statements?" and "How are dictionaries implemented in CPython?" (Concepts)
- Guido van Rossum, Barry Warsaw and Alyssa Coghlan, [PEP 8: Style Guide for Python Code](https://peps.python.org/pep-0008/), created 5 July 2001: four spaces per level, spaces preferred, no mixing with tabs, code read more often than written (Concepts, Introduction)
- [Applications for Python](https://www.python.org/about/apps/): the Package Index's Requests, "a powerful HTTP client library", and Paramiko, "implementing the SSH2 protocol" (Introduction)
- [Netmiko](https://github.com/ktbyers/netmiko): "Multi-vendor library to simplify Paramiko SSH connections to network devices" (Introduction)
- [`platform.python_version()`](https://docs.python.org/3/library/platform.html#platform.python_version): the version string (Task 1)
- [Python tutorial, Data Structures](https://docs.python.org/3/tutorial/datastructures.html): lists, `append()`, dictionaries (Part 2, Part 3)
- [`json` module](https://docs.python.org/3/library/json.html): `json.load()` and the JSON-to-Python conversion table (Part 2)
- [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259.html): the JSON format (Part 2)
- [Python tutorial, More Control Flow Tools](https://docs.python.org/3/tutorial/controlflow.html): `for`, `if`/`elif`/`else`, defining functions, docstrings (Part 2, Part 3)
- [Python tutorial, Input and Output](https://docs.python.org/3/tutorial/inputoutput.html): f-strings, `open()` modes, `write()` (Part 3)
- [Python built-in functions, `open()`](https://docs.python.org/3/library/functions.html#open): modes `w`, `a` and `x` (Part 3 quiz)
