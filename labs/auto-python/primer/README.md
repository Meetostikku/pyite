# Why automate, and where Python fits

## Introduction

**What automation is.** Logging in to one router and typing a command is quick. Logging in to forty routers, typing the same
command, reading forty screens and writing down what you saw takes an afternoon, and you will misread
at least one screen. Automation means handing that work to a program: it logs in, asks, reads the
answer and writes the report, the same way every time.

**Why Python.** This module teaches Python, the programming language most network and systems engineers use for that
work. Python is a good first language: its code reads close to plain English, and its libraries
(ready-made code you load into your own program) already know how to log in to routers over Secure
Shell (SSH), call web services and read every common data format. This reading lesson has nothing to
run. It explains the ideas the labs use; each lab then teaches them again, hands on.

**Where network automation came from.** Operators scripted their routers long before routers offered an
interface built for programs. They scripted the command-line interface (CLI) they typed into by hand. The
report of a 2002 workshop notes that a saved sequence of text commands "can easily be replayed", and that
people who have learned a device's CLI naturally use it to automate configuration changes too
([RFC 3535 §2.4](https://www.rfc-editor.org/rfc/rfc3535.html)). The same report lists what goes wrong when a
program reads text meant for people; the section on structured data shows it on a real router.

In June 2002 the Internet Architecture Board held the workshop where network operators told protocol developers what they needed. Its operators asked for a clear distinction between configuration data and other data, and for a way to dump and restore whole configurations, among other things ([RFC 3535](https://www.rfc-editor.org/rfc/rfc3535.html)). Those requests fed the work that became the Network Configuration Protocol (NETCONF) ([RFC 6244 §1](https://www.rfc-editor.org/rfc/rfc6244.html#section-1)). This module ends with it, in `py-net-netconf`, which tells that protocol's own story.

**Where Python came from.** In 1989 Guido van Rossum was a programmer at a government-run research lab in Amsterdam, working on Amoeba, a
distributed operating system. Amoeba needed small system-administration tools. Writing them in C was taking
too long, and the Bourne shell wouldn't work for them, for a variety of reasons. There was nothing in between.

The lab closed for the week around Christmas 1989, so he spent it on a "hobby" project: an interpreter
for a new scripting language. He based it on ABC, a teaching language he had helped build at the lab, and
named it after Monty Python's Flying Circus. A first working version ran in the first months of 1990.

ABC had taught him what not to do. It was a closed system with only the most basic input and output,
so it was hard to add new operations, and it never caught on with Unix programmers. The section "What a
script is, and how Python runs it" shows the gap Python filled.

**Where it's used today.** Python sits under much of the tooling in this subject. Netmiko, Nornir and
ncclient, the libraries this module's labs use, are Python libraries. NetBox, the source of truth in
`auto-sot`, is built on Django, a framework for Python, and its documentation calls Python "already a
favorite among network engineers" ([NetBox documentation](https://docs.netbox.dev/en/stable/)). FRRouting
(FRR), the router software in these labs, tests itself with topotests, which run under Python 3 and are
started with pytest ([FRR developer documentation: Topotests](https://docs.frrouting.org/projects/dev-guide/en/latest/topotests.html)).
And Linux distributions ship package tools written in Python, such as Fedora's dnf
([PEP 668, Motivation](https://peps.python.org/pep-0668/#motivation)).

**Where this lesson fits.** This is the first lesson of the Automation subject and of its first module,
`auto-python`. It comes before any lab: `py-reading-data-formats` follows with the formats scripts read
and write, then the `py-net-*` labs (`py-net-basics` to `py-net-netconf`) put Python to work on real
routers, and `py-troubleshooting` ends the module. The map below shows that order, and the last section
says where the subject goes after Python.

## Before you start

This module starts from zero: you don't need to have written a program before. The examples are about
routers, so it helps to know three networking words: the Border Gateway Protocol (BGP) is how routers exchange
information about which networks they can reach, a *peer* (or neighbor) is another router that one speaks BGP
with, and an autonomous system (AS) is a set of routers under one technical administration, named in BGP by its
AS number ([RFC 4271 §1.1](https://www.rfc-editor.org/rfc/rfc4271.html)). Nothing more is assumed.

Two lessons make good background, and neither is required:

- `bash-primer`: what a script is and how Linux runs one, told for bash. Python scripts start the same way.
- `auto-primer`: the next module's lesson, the network engineer's view of automation on routers that run SR
  Linux, Nokia's network operating system. It covers data models, datastores (places where a router holds its
  configuration and state) and the gRPC Network Management Interface (gNMI), a protocol for retrieving and
  changing configuration and for streaming telemetry.

## The big picture

The map shows this module's lessons in order. The card after it runs one check, a show command on
every router, by hand and by script.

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

```show
title: "Forty routers, by hand and by script"
text: "The same check, one show command on every router, done twice."
simplifies: "Four steps of one check; the labs start with two routers and an SR Linux node."
scene:
  type: lanes
  lanes: [{hand: by hand}, {py: a Python script}]
  slots: [{login: log in}, {ask: ask}, {read: read the answer}, {report: write it down}]
simulate:
  - caption: "By hand, forty logins, one at a time. A script logs in over SSH with a library that already knows how."
    pins: {now: login}
    mark: {hand.login: {text: forty times, tone: warn}, py.login: {text: a library does it, tone: ok}}
  - caption: "Both ask the same question. The script asks for the answer as JSON when the router offers it."
    pins: {now: ask}
    mark: {hand.ask: {text: typed each time, tone: warn}, py.ask: {text: the same every time, tone: ok}}
  - caption: "A person reads forty screens and misreads one. The script reads a field by name."
    pins: {now: read}
    mark: {hand.read: {text: forty screens, tone: bad}, py.read: {text: one field by name, tone: ok}}
  - caption: "The report comes out the same way every run, so tomorrow's can be compared with today's."
    pins: {now: report}
    mark: {hand.report: {text: notes, tone: warn}, py.report: {text: a report file, tone: ok}}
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
* **Reviewable.** A script is text. A colleague can read it before it touches the network, and Git,
  a version-control tool, keeps every change with who made it and why. Nobody can review what was typed into a terminal last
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

Python itself began as an answer to the problem this module is about. In 1989 its author needed small
system-administration tools for Amoeba, a distributed operating system. Writing them in C, a language
compiled to machine code, was taking too long, and the Bourne shell (`sh`, the Unix command shell) wouldn't
work for them. **Python was made to bridge the gap between C and the shell, and to lean on the system
around it instead of shutting it out.** That is the job it still does here: quicker to write than C, more
careful than typing. The card shows the choices of the time, and the Introduction tells the story.

```show
title: The gap Python filled, 1989
text: "The tools a programmer at the Amsterdam lab had for Amoeba's admin utilities, and what each lacked (van Rossum's 1996 foreword and 2009 history blog)."
simplifies: Three tools stand for the choices of the time; van Rossum's accounts name C, the Bourne shell and ABC.
stage:
  nodes:
    c: {at: [40, 40], icon: "📄", label: C (compiled)}
    sh: {at: [40, 160], icon: "📄", label: Bourne shell}
    abc: {at: [40, 280], icon: "📄", label: ABC}
    py: {at: [260, 280], icon: "🐍", label: Python}
    amoeba: {at: [480, 160], kind: server, label: Amoeba admin tools}
  links:
    - c-amoeba
    - sh-amoeba
    - abc-amoeba
    - {abc-py: based on}
    - py-amoeba
tables:
  "writing an admin tool":
    columns: [tool, the problem]
    rows: []
simulate:
  - caption: "C, compiled to machine code, could do anything, but each system-administration utility was taking too long to write."
    send: [{from: c, to: amoeba, label: admin utility, color: "#e8590c", drop: too slow to write}]
    tables: {"writing an admin tool": {set: [[C, too slow to develop]]}}
  - caption: "The Bourne shell was quick to write, but it wouldn't work for these utilities on Amoeba."
    send: [{from: sh, to: amoeba, label: admin utility, color: "#e8590c", drop: "wouldn't work"}]
    tables: {"writing an admin tool": {set: [[Bourne shell, "wouldn't work on Amoeba"]]}}
  - caption: "ABC, the teaching language he had helped build, was elegant but closed: only basic input and output, and hard to extend."
    send: [{from: abc, to: amoeba, label: admin utility, color: "#e8590c", drop: closed system}]
    tables: {"writing an admin tool": {set: [[ABC, "closed, hard to extend"]]}}
  - caption: "Christmas week 1989: a new interpreter, ABC's clarity open to Unix. It bridged the gap between C and the shell, and ran by early 1990 (van Rossum, 2009)."
    send:
      - {from: abc, to: py, label: ABC's clarity}
      - {from: py, to: amoeba, label: admin utility, at: 0.8, color: "#2b8a3e"}
    ports: {amoeba:py: {text: ran by 1990, tone: ok}}
    tables: {"writing an admin tool": {set: [[Python, "bridges C and the shell"]]}}
```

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
text: "Who reads what: the shell only starts python3, and the interpreter reads report.py from the top. The table is what the interpreter holds after each step."
simplifies: "Python compiles the file to an internal form before running it; that step and loading the json module's own file are left out. The run used the four-line script above and a routers.json with three routers."
scene:
  - {type: terminal, host: "root@ctl: /tmp/apy", prompt: "#", from: "throwaway run on py-net ctl, Python 3.13.5"}
  - type: table
tables:
  "the interpreter's variables":
    columns: [name, value]
    rows: []
simulate:
  - caption: "You type python3 report.py. The shell finds the program python3 and starts it with one argument, the file name. The shell itself never reads the Python."
    run: {cmd: "python3 report.py; echo \"exit status $?\""}
  - caption: "The interpreter opens report.py and reads it from the top. Line 1 loads the json module and names it json."
    tables: {"the interpreter's variables": {set: [[json, "the json module"]]}}
  - caption: "Line 2 opens routers.json and turns its text into a Python list of three dictionaries, one per router."
    tables: {"the interpreter's variables": {set: [[routers, "a list of 3 dictionaries"]]}}
    mark: {"the interpreter's variables": {routers: ok}}
  - caption: "The loop runs its body once per router. On the first pass r is r1's dictionary, and print writes its two values."
    run: {out: "r1 65001", hl: {"r1 65001": ok}}
    tables: {"the interpreter's variables": {set: [[r, "r1's dictionary"]]}}
    mark: {"the interpreter's variables": {routers: null, r: info}}
  - caption: "Two more passes print r2 and r3. Then there are no items left, and no lines left in the file."
    run: {out: "r2 65002\nr3 65003", hl: {"r3 65003": ok}}
    tables: {"the interpreter's variables": {set: [[r, "r3's dictionary"]]}}
  - caption: "The script ends, its variables are gone, and python3 returns exit status 0 to the shell, which echo $? prints."
    run: {out: "exit status 0", hl: {"exit status 0": ok}}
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

Think of a filing cabinet. A **dictionary** is one folder with labeled tabs: look up the tab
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
text: "r1[\"interfaces\"][1][\"address\"], one lookup at a time at the >>> prompt, then a name that isn't there."
simplifies: "The dictionary is the one in the text above, typed on one line. Python does the whole path in one expression; here it is split into steps."
scene:
  - type: tree
    nodes:
      - {id: r1, label: "r1 (dictionary)"}
      - {id: host, parent: r1, label: "hostname: 'r1'"}
      - {id: asn, parent: r1, label: "asn: 65001"}
      - {id: ifs, parent: r1, label: "interfaces (list)"}
      - {id: if0, parent: ifs, label: "[0] eth1 (dictionary)"}
      - {id: if0a, parent: if0, label: "address: 192.168.0.1/24"}
      - {id: if1, parent: ifs, label: "[1] eth2 (dictionary)"}
      - {id: if1a, parent: if1, label: "address: 10.0.1.0/31"}
      - {id: lo, parent: r1, label: "loopback: not there", hidden: true}
  - {type: terminal, host: "root@ctl: /tmp/apy", prompt: "#", from: "throwaway run on py-net ctl, Python 3.13.5"}
simulate:
  - caption: "r1 is a dictionary. [\"interfaces\"] asks it for the value under that name, and the answer is a list of two dictionaries."
    run:
      cmd: python3
      out: |
        >>> r1["interfaces"]
        [{'name': 'eth1', 'address': '192.168.0.1/24'}, {'name': 'eth2', 'address': '10.0.1.0/31'}]
      hl: {"[{'name': 'eth1'": info}
    mark: {ifs: {text: "[\"interfaces\"]", tone: info}}
  - caption: "[1] asks the list for its item at position 1. Positions count from 0, so that is the second item, the eth2 dictionary."
    run:
      out: |
        >>> r1["interfaces"][1]
        {'name': 'eth2', 'address': '10.0.1.0/31'}
      hl: {"{'name': 'eth2', 'address': '10.0.1.0/31'}": info}
    mark: {if1: {text: "[1]", tone: info}}
  - caption: "[\"address\"] asks that dictionary for its address: the string 10.0.1.0/31. The path is done."
    run:
      out: |
        >>> r1["interfaces"][1]["address"]
        '10.0.1.0/31'
      hl: {"'10.0.1.0/31'": ok}
    mark: {if1a: {text: "the answer", tone: ok}}
  - caption: "Now r1[\"loopback\"]: r1 has no such name. Python stops with a KeyError traceback; its last line names the missing key."
    add: [lo]
    run:
      out: |
        >>> r1["loopback"]
        Traceback (most recent call last):
          File "<stdin>", line 1, in <module>
        KeyError: 'loopback'
      hl: {"KeyError: 'loopback'": bad}
    mark: {ifs: null, if1: null, if1a: null, lo: {text: KeyError, tone: bad}}
  - caption: "r1.get(\"loopback\") asks the same question and gets None. The prompt prints nothing for None; print() shows it. A script can test for it and carry on."
    run:
      out: |
        >>> r1.get("loopback")
        >>> print(r1.get("loopback"))
        None
      hl: {"None": ok}
    mark: {lo: {text: "get() gives None", tone: ok}}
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
installed on top. This module uses Netmiko (log in to devices over SSH), Nornir (run a task on many
devices), ncclient (speak NETCONF, short for Network Configuration Protocol), requests (call web services),
and PyYAML and Jinja2 (read data files in YAML, short for YAML Ain't Markup Language, and fill in templates; the next lesson explains both).

The usual installer is `pip`, which downloads packages from the Python Package Index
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

The problem PEP 668 set out to solve is concrete. Linux distributions often have package-management tools that are themselves written in Python, so a package installed with pip can break them. The PEP's example: it is possible to unintentionally break Fedora's dnf command with a pip install command, "making it hard to recover". Worse, trying to undo a system-wide install with pip can remove packages that the system's package manager shipped ([PEP 668, Motivation](https://peps.python.org/pep-0668/#motivation)). The marker file trades a moment of annoyance for a system whose own tools keep working.

<details class="deeper"><summary>Going deeper: where virtual environments and the marker file came from</summary>

Virtual environments began outside Python itself, in third-party tools such as virtualenv. PEP 405, created by Carl Meyer in June 2011 for Python 3.3, brought them into Python.

Its motivation names the problem: existing tools suffered from "lack of support from the behavior of Python itself", so virtualenv had to copy the Python binary, duplicate much of Python's site module, which sets up where packages are found, and copy or link an ever-changing set of standard-library modules into each environment. Built-in support, the PEP argued, could lower maintenance, raise reliability and be more easily available to all Python users ([PEP 405](https://peps.python.org/pep-0405/)).

PEP 668, which defined the marker file for externally managed Pythons, was written by eight authors in May 2021
([PEP 668](https://peps.python.org/pep-0668/)).

</details>

In this module's labs the controller, `ctl`, has a virtual environment already built at `/opt/pyite/venv`.
Its `bin` folder is on the `PATH`, so typing `python3` on `ctl` runs that environment's Python. It was made
so that it also sees Debian's own packages (`python3 -m venv --system-site-packages`): Netmiko, ncclient,
requests, PyYAML and Jinja2 are Debian packages, and the environment itself holds only the Nornir packages
Debian doesn't have.

Everything was installed when the lab image was built, and the system Python on `ctl`
has no `pip` at all. Nothing is downloaded while a lab runs: the labs have no internet connection, and they
don't need one. At work you make your own environment with
`python3 -m venv <folder>`.

```show
title: Where a package goes
text: "Where python3 and its packages really are on ctl, the controller of this module's labs."
simplifies: "pip show is cut to four lines, and pip install to its first line (its dependencies, each also already satisfied, are left out). pip install ran with --no-index, so it could not have downloaded anything."
scene: {type: terminal, host: "root@ctl: ~", prompt: "#", from: "throwaway run on py-net ctl (pyite/auto, Debian 13), Python 3.13.5"}
simulate:
  - caption: "On ctl, python3 and pip are the virtual environment's, in /opt/pyite/venv/bin: that folder comes first on the PATH."
    run:
      cmd: which python3 pip
      out: |
        /opt/pyite/venv/bin/python3
        /opt/pyite/venv/bin/pip
      hl: {"/opt/pyite/venv/bin/python3": ok}
  - caption: "Debian's own Python, /usr/bin/python3, carries the EXTERNALLY-MANAGED marker of PEP 668: installers must leave it alone."
    run:
      cmd: ls /usr/lib/python3*/EXTERNALLY-MANAGED
      out: /usr/lib/python3.13/EXTERNALLY-MANAGED
      hl: {EXTERNALLY-MANAGED: warn}
  - caption: "This image goes one step further: the system Python has no pip at all, so nothing can be installed into it by mistake."
    run:
      cmd: /usr/bin/python3 -m pip install netmiko
      out: "/usr/bin/python3: No module named pip"
      hl: {"No module named pip": warn}
  - caption: "Netmiko is there all the same. It is a Debian package, in Debian's folder, and the environment was made to see Debian's packages too."
    run:
      cmd: pip show netmiko
      out: |
        Name: netmiko
        Version: 4.5.0
        Location: /usr/lib/python3/dist-packages
        Required-by: nornir-netmiko
      hl: {"/usr/lib/python3/dist-packages": info}
  - caption: "So pip install has nothing to do: netmiko and every package it needs are already satisfied, and no download is needed. The labs have no internet connection, and they don't need one."
    run:
      cmd: pip install --no-index netmiko
      out: |
        Requirement already satisfied: netmiko in /usr/lib/python3/dist-packages (4.5.0)
      hl: {"Requirement already satisfied": ok}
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

Operators have known this for a long time. The report of a 2002 workshop, Request for Comments (RFC) 3535, records that using command line interfaces as a programmatic interface "is troublesome because of parsing complexities" ([RFC 3535 §2.4](https://www.rfc-editor.org/rfc/rfc3535.html)). The Introduction says what came of it.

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
text: "r1's BGP summary for people and the same summary as JSON, while its session to r2 is down and a few seconds after it comes up."
simplifies: "One peer of two; the text is cut to the columns up to State/PfxRcd and the JSON to two keys. Measured on the py-net routers with neighbor 10.0.1.0 shutdown on r2, then no shutdown, so the prefix count is 2, not the 0 of the example above."
scene:
  - {type: terminal, host: "r1 (FRR 10.4.1)", prompt: "r1#", from: "py-net-ssh, r1 FRR 10.4.1, session to r2 shut on r2 and back"}
  - type: table
tables:
  "what each script reports":
    columns: [moment, text script reads, JSON script reads]
    rows: []
simulate:
  - caption: "Before. The session is not up, so the State/PfxRcd column holds the state, Active: r1 keeps trying to connect."
    run:
      cmd: show bgp summary
      out: |
        Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd
        10.0.1.1        4      65002         8         7        0    0    0 00:00:11       Active
      hl: {Active: warn}
    tables: {"what each script reports": {set: [[before, Active, ""]]}}
  - caption: "The JSON form names each value: state is Active, and pfxRcd, the prefixes received, is 0."
    run:
      cmd: show bgp summary json
      out: |
        "10.0.1.1":{
          "pfxRcd":0,
          "state":"Active",
      hl: {"\"state\":\"Active\"": warn}
    tables: {"what each script reports": {set: [[before, Active, Active]]}}
  - caption: "The session comes up. Up/Down now says how long it has been up, and the same column holds the count of prefixes received, 2, instead of a state."
    run:
      cmd: show bgp summary
      out: |
        Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd
        10.0.1.1        4      65002        15        14        6    0    0 00:00:04            2
      hl: {"00:00:04            2": bad}
    tables: {"what each script reports": {set: [[after, "2 (a count, read as the state)", ""]]}}
    mark: {"what each script reports": {after: {text script reads: bad}}}
  - caption: "The JSON keeps each value under its own name: state is Established and pfxRcd is 2."
    run:
      cmd: show bgp summary json
      out: |
        "10.0.1.1":{
          "pfxRcd":2,
          "state":"Established",
      hl: {"\"state\":\"Established\"": ok}
    tables: {"what each script reports": {set: [[after, "2 (a count, read as the state)", Established]]}}
    mark: {"what each script reports": {after: {JSON script reads: ok}}}
  - caption: "The text script didn't crash: it reports a peer state of 2, the quiet way screen-scraping breaks. The JSON script is right before and after."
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
anything (read odd data, decide what to do next from what it found, or talk to a strange application
programming interface (API), the rules that let one program use another) and it does only what you wrote. Python is **procedural** (also called imperative): a recipe.

An **Ansible playbook** says *what state* a set of machines should be in, task by task, in YAML, a data format the
next lesson explains. Ansible's documentation says you "declare the desired state" and that when a system is already in it, "Ansible does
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

## Where this course goes after Python

The modules after this one build on it, in order:

- `automation` comes next. It drives SR Linux and FRR routers through their data models:
  - `auto-yang`: the YANG data model behind a router's configuration. The NETCONF lab here
    (`py-net-netconf`) sends configuration shaped by the same kind of model.
  - `auto-gnmi`: gNMI, the gRPC Network Management Interface, the other model-driven protocol, next to
    NETCONF. `py-net-netconf` links to it for the comparison.
- After Git review (`auto-gitops`), `auto-iac-intro` takes the first steps with Ansible and OpenTofu,
  against three FRR routers:
  - `auto-iac-inventory`, `auto-iac-templates`, `auto-iac-idempotence`, `auto-iac-roles`: Ansible, with
    Jinja2 templates and a source of truth in YAML.
  - `auto-iac-tofu-basics`, `auto-iac-tofu-state`, `auto-iac-pipeline`: OpenTofu's plan, apply and
    state, and a validate, apply and verify pipeline.
- `auto-ansible` and `auto-opentofu` go deeper into each tool, `auto-sot` keeps the network's intended
  state in NetBox, and `auto-cicd` and `auto-network-testing` check and ship a change.
- `auto-monitoring` comes last. It watches the routers with Prometheus and Grafana.

If you already write bash, `bash-scripts-automation` is the same idea in a shell script: a check script
run every hour from a systemd timer. Reach for Python when the job needs structured data, an API or many
devices at once.

```show
title: "What this module unlocks"
text: "The Automation subject's modules after Python, as a tree, with what each builds on from here."
simplifies: "Module names only; each module's primer has its own map."
scene:
  type: tree
  layout: outline
  nodes:
    - {id: py, label: "auto-python (here)"}
    - {id: auto, label: "automation: YANG, gNMI", parent: py}
    - {id: mon, label: "auto-monitoring", parent: auto}
    - {id: git, label: "auto-gitops: review", parent: py}
    - {id: iac, label: "auto-iac-intro", parent: git}
    - {id: ans, label: "auto-ansible", parent: iac}
    - {id: sot, label: "auto-sot: NetBox", parent: ans}
    - {id: tofu, label: "auto-opentofu", parent: sot}
    - {id: cicd, label: "auto-cicd", parent: tofu}
    - {id: nt, label: "auto-network-testing", parent: cicd}
simulate:
  - caption: "automation comes next: the data models behind a router's configuration. py-net-netconf already sends configuration shaped by one."
    mark: {auto: {text: "after py-net-netconf", tone: info}}
  - caption: "After Git review, auto-iac-intro takes first steps with Ansible and OpenTofu, which read the JSON, YAML and Jinja2 of this module."
    mark: {git: info, iac: {text: "templates: Jinja2", tone: info}}
  - caption: "Then each tool in depth, NetBox as the source of truth, pipelines, and tests that ask the network what it does."
    mark: {ans: info, sot: {text: "pynetbox, the API", tone: info}, tofu: info, cicd: info, nt: {text: "pytest, Nornir", tone: info}}
  - caption: "Monitoring comes last and builds on automation's telemetry: an exporter you write in Python."
    mark: {mon: {text: an exporter in Python, tone: ok}}
```

## Summary

- A script makes a repeated task repeatable, reviewable and fast at scale. It has no eyes, so it must check every answer that a person would have checked by instinct.
- The interpreter reads a script from the top, carries out each statement in order, and ends with an exit status: 0 for success, anything else for failure.
- At the interactive prompt, Python runs each line you type and prints its result. With a file, it runs the whole script with nobody typing.
- A router's facts are strings, numbers, Booleans, lists and dictionaries, one inside another. You reach one value by following a path from the outside in, counting list positions from 0.
- A virtual environment keeps one project's packages apart from other projects and from the operating system. The labs' controller already has one, so nothing is downloaded while a lab runs.
- Screen-scraping finds a value by its place in text laid out for people, so it can go wrong quietly when the text changes. JSON names every value, so a script asks for it by key.
- A Python script lists the steps, an Ansible playbook the state each task should reach, and an OpenTofu configuration what should exist, with a record of what it built.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Script | a program kept as a plain text file that another program reads and runs | Concepts for this lesson |
| Python interpreter | the program that reads Python code and carries it out | What a script is, and how Python runs it |
| Variable | a name that holds a value | What a script is, and how Python runs it |
| Traceback | the report Python prints when it stops on an error: where it was and what went wrong | What a script is, and how Python runs it |
| List | values in order, found by position, counting from 0 | The shapes of data: strings, numbers, lists and dictionaries |
| Dictionary | values looked up by name, the key | The shapes of data: strings, numbers, lists and dictionaries |
| Path | the names and positions you follow, from the outside in, to reach one value | The shapes of data: strings, numbers, lists and dictionaries |
| Standard library | the modules that come with Python | Libraries, packages and virtual environments |
| Virtual environment | a private folder of installed packages for one project | Libraries, packages and virtual environments |
| Structured data | data whose shape a program can rely on: every value has a name and a type | Structured data against screen-scraping |
| Screen-scraping | getting data by cutting values out of the text a device prints for people | Structured data against screen-scraping |
| Procedural and declarative | a recipe of steps, or a description of the wanted result | Where Python, Ansible and OpenTofu fit |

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
- `py-net-api`: calling an API over the Hypertext Transfer Protocol (HTTP) with `requests`: status codes, authentication and errors.
- `py-net-scale`: Nornir, one task on many devices at once, and a report that names the host that failed.
- `py-net-netconf`: NETCONF with ncclient: read the configuration, change a candidate, commit.
- `py-troubleshooting`: three tickets with hidden faults in scripts and their data.
- `bash-primer`: the `#!` line and exit statuses, the same for Python as for bash.
- `bash-scripts-automation`: a check script in bash, run every hour from a systemd timer.
- `auto-iac-inventory` and `auto-iac-tofu-basics`: Ansible and OpenTofu, in `auto-iac-intro`.

## Reference

- Guido van Rossum, ["Foreword for Programming Python (1st ed.)"](https://www.python.org/doc/essays/foreword/), 1996: the hobby project for the week around Christmas 1989, a descendant of ABC for Unix/C programmers, the Monty Python name, ABC as a closed system (Introduction).
- Guido van Rossum, ["Personal History - part 1, CWI"](http://python-history.blogspot.com/2009/01/personal-history-part-1-cwi.html), The History of Python blog 2009: Amoeba's system-administration utilities, C taking too long, the Bourne shell not working, "bridge the gap between C and the shell", a working version in the first months of 1990 (what a script is, Introduction).
- [The Python Tutorial, §2 Using the Python Interpreter](https://docs.python.org/3/tutorial/interpreter.html): interactive mode and the `>>>` primary prompt; "reads and executes a script from that file"; `python -c` and `python -m` (what a script is).
- [The Python Tutorial, §3 An Informal Introduction to Python and §5 Data Structures](https://docs.python.org/3/tutorial/introduction.html): strings, numbers, lists and indexes from 0, dictionaries (the shapes of data).
- [The Python Tutorial, §8 Errors and Exceptions](https://docs.python.org/3/tutorial/errors.html): syntax errors found before running, exceptions such as `KeyError` raised while running, tracebacks (what a script is, the shapes of data); exit status 1 after an unhandled exception measured with Python 3.13.5 on the labs' `pyite/auto` image, where `python3` is `/opt/pyite/venv/bin/python3`.
- [Python Standard Library: dict.get](https://docs.python.org/3/library/stdtypes.html#dict.get): returns a default (`None`) instead of raising `KeyError` (the shapes of data).
- [Python Standard Library: json](https://docs.python.org/3/library/json.html): `json.load` and `json.loads` (what a script is, structured data).
- [Python Standard Library: venv](https://docs.python.org/3/library/venv.html): "their own independent set of Python packages", isolation from the base Python, running the environment's Python by path without activating it (virtual environments).
- [PEP 668: Marking Python base environments as "externally managed"](https://peps.python.org/pep-0668/): the `EXTERNALLY-MANAGED` marker; installers "neither install nor remove packages" there by default and point to a virtual environment. The marker is present in `/usr/lib/python3.13` on the labs' Debian 13 image (measured).
- [PEP 405: Python Virtual Environments](https://peps.python.org/pep-0405/), Carl Meyer, created 13 June 2011, Python 3.3: the Motivation section on virtualenv's workarounds and the case for built-in support (Going deeper: where virtual environments and the marker file came from).
- [PEP 668, Motivation](https://peps.python.org/pep-0668/#motivation), created 18 May 2021: distros' package tools written in Python, the Fedora dnf example, removing packages the system shipped (virtual environments, Introduction).
- J. Schoenwaelder, [RFC 3535: Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: §2.4 the CLI as a programmatic interface, saved commands "can easily be replayed" and CLI use for automating configuration changes, §3 the operators' requirements (structured data, Introduction).
- P. Shafer, [RFC 6244: An Architecture for Network Management Using NETCONF and YANG](https://www.rfc-editor.org/rfc/rfc6244.html), June 2011: §1 the NETCONF working group formed on the workshop's directions (Introduction).
- [Python Packaging User Guide: Installing packages](https://packaging.python.org/en/latest/tutorials/installing-packages/): `pip` and the Python Package Index (libraries).
- [FRR User Guide: BGP, Displaying BGP information](https://docs.frrouting.org/en/latest/bgp.html#displaying-bgp-information): `show bgp summary` and its `json` option. The text and JSON shown were measured on FRR 10.4.1 for this lesson (structured data).
- [Netmiko](https://github.com/ktbyers/netmiko): "Multi-vendor library to simplify Paramiko SSH connections to network devices" (libraries).
- [Nornir documentation](https://nornir.readthedocs.io/en/latest/): an automation framework written in Python, handling the inventory and dispatching tasks to devices (libraries).
- [ncclient](https://github.com/ncclient/ncclient): "Python library for NETCONF clients" (libraries).
- [RFC 6241: Network Configuration Protocol (NETCONF)](https://www.rfc-editor.org/rfc/rfc6241.html) (libraries, this subject and the automation module).
- [Ansible documentation: Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): SSH with existing credentials, no added software on managed machines, YAML playbooks, "declare the desired state", no change when already in that state (where each tool fits).
- [OpenTofu documentation: What is OpenTofu?](https://opentofu.org/docs/intro/): declarative files that "describe the end state of your infrastructure", the execution plan, the state file, providers (where each tool fits).
- [RFC 4271: A Border Gateway Protocol 4 (BGP-4)](https://www.rfc-editor.org/rfc/rfc4271.html), §1.1: BGP systems exchange network reachability information; an autonomous system is "a set of routers under a single technical administration"; peers (Before you start).
- [NetBox documentation](https://docs.netbox.dev/en/stable/): "Powered by Python", built on the Django framework for Python, "already a favorite among network engineers" (Introduction).
- [FRR developer documentation: Topotests](https://docs.frrouting.org/projects/dev-guide/en/latest/topotests.html): "a suite of topology tests for FRR"; "Topotests run under python3", started with `pytest` (Introduction).
- [SR Linux documentation](https://learn.srlinux.dev/): SR Linux as a network operating system; [gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): retrieval and modification of configuration and telemetry streams; [RFC 8342](https://www.rfc-editor.org/rfc/rfc8342.html) §3: a datastore as "a conceptual place to store and access information" (Before you start).
- [Git](https://git-scm.com/): "a free and open source distributed version control system"; [MDN, API](https://developer.mozilla.org/en-US/docs/Glossary/API): an API as a set of features and rules that lets software interact with a program (Concepts).
