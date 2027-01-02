# From bash to Python: scripts for administrators

## Introduction

**What this lesson is about, and the problem it solves.** Most administrators start with bash, for good reason: a few lines run five commands and stop on the first failure. Then the script grows. It needs a list of servers with a few facts about each, it reads a JavaScript Object Notation (JSON) reply, it writes a comma-separated values (CSV) report, and it must explain its failures clearly. Bash can do some of this, but each step gets harder to write and read.

Python is the usual next tool. It is a general programming language, and its standard library already reads JSON and CSV files, parses command-line options, writes log messages and runs other programs. This lesson is about that step: when to take it, how to set up Python so that it doesn't fight the operating system, and which parts of the language and library a short administration script really needs.

**How Python began.** In 1989 Guido van Rossum was working on Amoeba, a distributed operating system, at a research institute. The group needed a better way to do system administration than writing C programs or Bourne shell scripts, because Amoeba's own system calls were hard to reach from the shell. His experience with error handling in Amoeba also made him value exceptions.

He judged that a language for one system only would be foolish, so he started one that could be extended, during the Christmas holidays of that year, and published it in February 1991 ([Python, general questions](https://docs.python.org/3/faq/general.html)). Van Rossum took the idea of grouping by indentation from ABC, an earlier language he had helped to build ([Python, general questions](https://docs.python.org/3/faq/general.html)).

**Where this lesson fits.** The primer `bash-primer` tells where shell scripts came from, and the `bash-scripts` series (`bash-scripts-conditions` to `bash-scripts-automation`) builds them. This reading comes after that series and before `bash-git`. The diagram shows the choice it is about:

```mermaid
flowchart TD
  T["a task to automate"] --> Q1{"mostly running<br/>other commands?"}
  Q1 -- yes --> Q2{"under about 100 lines,<br/>simple control flow?"}
  Q1 -- no --> PY["write it in Python"]
  Q2 -- yes --> SH["bash is fine"]
  Q2 -- no --> PY
  SH --> G{"it grows: JSON, CSV,<br/>nested data, many errors"}
  G --> PY
```

## Before you start

Read `bash-primer` first: it explains what a script is, how the kernel reads the `#!` line, and what an exit status means. This lesson builds on all three. The bash series labs help too, above all `bash-scripts-input-loops` (arguments and loops) and `bash-scripts-functions-errors` (functions and `set -euo pipefail`), because this lesson keeps comparing Python with what they taught.

This is a reading, not a lab. It shows short pieces of Python and the commands around them, and starts nothing. The Python course has hands-on labs: `py-primer` is the gentle start, and `py-net-basics` has you type and run your first Python script. You can try the commands on your own Debian or Ubuntu machine.

## Concepts for this lesson

- **Interpreter.** The program, `python3`, that reads Python code and carries it out, as `/bin/bash` does for bash.
- **Script and module.** Both are files ending in `.py`. You *run* a script; you *import* a module so that another file can use its functions. One file can be both.
- **Standard library.** The modules that come with Python itself, such as `json` and `subprocess`.
- **Package and pip.** A *package* is code someone else published; `pip` is the tool that installs packages, usually from the Python Package Index (PyPI).
- **Virtual environment (venv).** A folder with its own Python and packages for one project, apart from the system's Python.
- **Exception.** Python's way of signaling an error while the program runs. Unless the code handles it, the program stops and prints a *traceback*.
- **Exit status.** The number a program returns when it ends: 0 for success, as in bash.

## When a bash script should become Python

**The plain idea.** Bash is glue: excellent at starting programs and passing their output along, poor at holding data and handling errors in detail. A script that spends more time shaping data than running commands has outgrown bash.

Think of bash as a power strip. It is the quickest way to plug five tools into one socket, and nobody should write a program to do that. But a power strip cannot measure, decide or record; for that you need a device with its own controls. The analogy stops in one place: Python can also start other programs, so moving to Python doesn't mean giving up the commands you know. You call them from Python instead.

Google's Shell Style Guide gives a rule that many teams follow. It says shell "should only be used for small utilities or simple wrapper scripts", and it is a fair choice if you are mostly calling other programs and doing little data manipulation. Its hard line: when a script is more than 100 lines long, or uses control flow that is not straightforward, rewrite it in a more structured language now. The guide adds a warning worth remembering: scripts grow, and an early rewrite costs less than a late one.

Python itself was started partly for this problem: its author's group needed a better way to do system administration than C programs or shell scripts. The Introduction tells that story.

**What the move costs.** Python is another thing that must be present, in a suitable version, on every machine that runs the script. Simple jobs get longer: a line that joins three commands with pipes in bash can become ten lines of Python. And your colleagues must be able to read it. If a script is ten lines of commands in a row and nobody has ever had trouble with it, leave it in bash.

Three kinds of work push a script over that line:

- **Data structures.** The bash manual says bash provides "one-dimensional indexed and associative array variables". There is no list of records, and no array inside an array. Python has lists and dictionaries that nest freely: a list of servers, each a dictionary of facts, each fact itself a list.
- **Error handling.** Bash reports a failure as an exit status, and `set -e` stops the script on many, though not all, failures (`bash-scripts-functions-errors` shows the exceptions). Python raises a named exception that says what went wrong, and lets you handle one kind of failure and let the others stop the script.
- **Parsing.** Bash has no reader for JSON or CSV; you cut fields out of text. Python's standard library reads both into lists and dictionaries.

```show
title: The same task in bash and in Python
text: "A report that reads a list of servers, runs one command per server and writes a CSV file. Step through how each language does each step."
simplifies: "One construct per cell; real scripts mix several. The bash column names the tool a bash script usually reaches for."
scene:
  type: table
  from: "bash(1) Arrays; Python 3 docs: argparse, subprocess, json, csv; Google Shell Style Guide"
tables:
  "step by step":
    columns: [step, bash, Python]
    rows:
      - [read options, "getopts", "argparse"]
      - [hold the data, "1-D arrays only", "lists and dicts, nested"]
      - [run a command, "the command itself", "subprocess.run([...])"]
      - [read JSON, "no reader in bash", "json.load(f)"]
      - [handle a failure, "$? or set -e", "try / except"]
      - [write CSV, "printf with commas", "csv.DictWriter"]
simulate:
  - caption: "Reading options is a draw. bash has the getopts builtin, Python has the argparse module; argparse also writes the --help text for you."
    mark: {"step by step": {read options: info}}
  - caption: "Running commands is bash's home ground: you just type the command. Python needs subprocess.run and a list of words, which is more to write."
    mark: {"step by step": {read options: muted, run a command: ok}}
  - caption: "Holding data is where bash runs short. One server's facts fit an associative array, but a list of servers with facts each needs nested data, and bash arrays are one-dimensional."
    mark: {"step by step": {run a command: muted, hold the data: warn}}
  - caption: "A JSON reply or a CSV report needs a parser. bash has none, so the script cuts text; Python reads and writes both with standard modules."
    mark: {"step by step": {hold the data: muted, read JSON: warn, write CSV: warn}}
  - caption: "Errors: bash sees only a number in $?. Python's exception says what failed, and try/except lets the script handle one failure and stop on the others."
    mark: {"step by step": {read JSON: muted, write CSV: muted, handle a failure: warn}}
  - caption: "In the end, a script that mostly runs commands stays in bash. Once data and error handling are most of the work, Python is shorter and clearer."
    mark: {"step by step": {read options: ok, run a command: ok, hold the data: ok, read JSON: ok, handle a failure: ok, write CSV: ok}}
```

```quiz
question: "A 40-line bash script restarts three services and checks each one's exit status. A colleague says it should be rewritten in Python because Python is better. What does the style guide's rule say?"
choices:
  - text: "Keep it in bash: it is short, it mostly runs other programs and its control flow is simple"
    correct: true
    why: "That is exactly the job the guide says shell is for. Rewriting it adds code without adding anything the script needs."
  - text: "Rewrite it: any script that checks exit statuses needs exceptions"
    why: "Checking an exit status is what bash does well. Exceptions pay off when there are many kinds of failure to tell apart."
  - text: "Rewrite it once it passes 40 lines"
    why: "The guide's line is 100 lines or control flow that isn't straightforward, and the length is a hint, not the reason: data handling is."
```

## The interpreter, the shebang and modules

**The plain idea.** A Python script is a text file. To run it, the kernel needs to know which program reads it, exactly as for bash. The first line says so.

The Python tutorial gives the line to use:

```text
#!/usr/bin/env python3
```

- `#!` must be the file's first two characters. The kernel reads them, as `bash-primer` showed.
- `/usr/bin/env` is a small program that searches your `PATH` for the next word and runs what it finds first.
- `python3` is the interpreter it looks for: whichever comes first on your `PATH`, which matters for virtual environments.

**Why the 3?** For years, two versions of Python that could not run each other's code lived side by side. The plain name might start either one, depending on the system. The Python community wrote down a convention in a Python Enhancement Proposal (PEP): a script that needs Python 3 should ask for it by that name, and system distributors should provide it under that name ([PEP 394](https://peps.python.org/pep-0394/)). PEPs are the numbered documents in which changes to Python are argued out. They are useful to an administrator, because they say *why* as well as *what*.

Python treats the line as a comment, because `#` starts a comment in Python too. The tutorial adds that on some platforms this line must end with a Unix line ending, not a Windows one. Then you give the file execute permission:

```text
chmod +x report.py
./report.py
python3 report.py
```

- `chmod +x report.py` adds execute permission, so the kernel will run the file.
- `./report.py` runs it through the `#!` line.
- `python3 report.py` runs it with the `python3` you name, and ignores the `#!` line. This works without execute permission.

**Script against module.** The tutorial defines a module as "a file containing Python definitions and statements", named after the file without `.py`. When another file runs `import report`, Python runs `report.py` once and makes its functions available. When you run `report.py` itself, Python runs the same code but sets a special variable, `__name__`, to `"__main__"`. So scripts end with this test:

```text
if __name__ == "__main__":
    main()
```

- `__name__` holds the module's name when the file is imported, and `"__main__"` when it is run.
- `main()` calls the function that does the script's work, only when the file is run. A colleague can import your `usage()` function without running your report.

**Why bother in a small script?** Because small scripts get reused. Without the test, a colleague who imports your file to borrow one function would set off the whole report, warnings and all. With it, the file is a tool when it is run and a toolbox when it is imported. It also makes the script testable, since a test can import a function and check it without running everything else.

`python3 -m <module>` is the other way to run code: the command-line documentation says it locates the module "using the standard import mechanism" and runs it as `__main__`. You will use it for `venv` and `pip` next.

<details class="deeper"><summary>Going deeper: where import looks</summary>

**Where import looks.** The tutorial lists the order: built-in modules, then the folders in `sys.path`, which starts with the folder of the script you ran, then the `PYTHONPATH` variable, then the installation's own folders, including one called `site-packages`. The script's own folder comes before the standard library. That detail causes a classic failure: a file of your own named like a standard module is imported in its place.

</details>

```quiz
question: "report.py starts with #!/usr/bin/env python3. It runs fine as ./report.py in your shell but fails in a colleague's shell with a different Python. Why can the two runs differ?"
choices:
  - text: "env runs the first python3 on each user's PATH, and the two PATHs lead to different interpreters"
    correct: true
    why: "env searches PATH at run time. If one PATH starts with a virtual environment's bin folder, that Python and its packages are used."
  - text: "The #! line is only a comment, so each shell picks its own interpreter"
    why: "Python treats it as a comment, but the kernel reads it to choose the program. The kernel starts env, and env searches PATH."
  - text: "The script needs to be compiled again for each user"
    why: "Python scripts are read by the interpreter each time they run; there is no separate build step for a user."
```

## Virtual environments, pip and the distribution's packages

**The plain idea.** Your distribution's own tools are written in Python, and they depend on the exact package versions the distribution installed. If you install or upgrade packages in that same Python for your script, you can break those tools. So you keep your script's packages in a folder of their own.

**A concrete picture of the damage.** PEP 668 gives an example. On Fedora, the package manager dnf is itself a Python program. A careless install can break it, which makes recovery hard, because the very tool you would use for the repair is the one that is broken ([PEP 668](https://peps.python.org/pep-0668/)). That is the situation all the rules in this section are trying to prevent: a small convenience for one script, paid for with the whole machine.

A virtual environment is like a toolbox for one job. You can fill it with whatever that job needs without rearranging the workshop's shared wall of tools. The analogy stops at the tools themselves: a toolbox holds its own tools, but a virtual environment's `python` is only a copy or a link of the Python it was made from, and its `pyvenv.cfg` file points back to that installation. Upgrade or remove that Python and the environment is affected too.

**What it costs.** Each environment keeps its own copies of the packages it uses, so ten projects may store the same library ten times. Security updates are the bigger price. The distribution's update tool looks after its own packages and knows nothing about yours. If a library in your environment has a flaw, nobody will fix it on that server until *you* do.

**Making one.** The module that makes environments, venv, has shipped with Python since version 3.3 ([Python, venv](https://docs.python.org/3/library/venv.html)). The `venv` documentation and the Python Packaging User Guide give these commands:

```text
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install requests
deactivate
```

- `python3 -m venv .venv` runs the `venv` module and creates the environment in the folder `.venv`. The guide suggests creating it inside your project under that name.
- `source .venv/bin/activate` runs the activation script in your current shell. The documentation says it adds the environment's `bin` folder to the front of your `PATH`, so `python3` now means the environment's Python.
- `python3 -m pip install requests` runs the environment's `pip` and installs the package `requests` into the environment. The guide writes `python3 -m pip`, not just `pip`: `-m` runs pip as a module of the `python3` you name, so there is no doubt which Python it installs for.
- `deactivate` puts your `PATH` back.

<details class="deeper"><summary>Going deeper: virtual environments before Python had them</summary>

Users built the idea first. A tool named virtualenv, by Ian Bicking, was already popular, but it had to copy the Python program, along with an ever-changing set of library files, to trick Python into looking elsewhere.

PEP 405 made the idea part of Python itself, so that a small settings file does the job instead ([PEP 405](https://peps.python.org/pep-0405/)).

</details>

On Debian the `venv` module comes in its own package, `python3-venv`, which you install with `apt` if `python3 -m venv` is missing.

```show
title: What python3 -m venv .venv creates
text: "Step through the folders of a new virtual environment, as the venv documentation describes them, then one package installed."
simplifies: "Only the parts the documentation names are drawn; pip's own files and the activate scripts for other shells are left out. X.Y stands for the Python version."
scene:
  type: tree
  layout: outline
  from: "Python 3 docs: venv (Creating virtual environments, How venvs work)"
  nodes:
    - {id: root, label: ".venv/"}
    - {id: cfg, parent: root, label: "pyvenv.cfg"}
    - {id: bin, parent: root, label: "bin/"}
    - {id: py, parent: bin, label: "python (copy or link)"}
    - {id: act, parent: bin, label: "activate"}
    - {id: tool, parent: bin, label: "a package's command", hidden: true}
    - {id: lib, parent: root, label: "lib/"}
    - {id: ver, parent: lib, label: "pythonX.Y/"}
    - {id: site, parent: ver, label: "site-packages/"}
    - {id: pkg, parent: site, label: "requests/", hidden: true}
simulate:
  - caption: "venv creates the folder and writes pyvenv.cfg. Its home key points to the Python that created the environment."
    mark: {root: {text: new, tone: info}, cfg: {text: "home = base Python", tone: info}}
  - caption: "bin/ holds a copy or a link of that Python, and the activate script that puts bin/ first on your PATH."
    mark: {cfg: muted, py: {text: "the venv's python", tone: ok}, act: {text: "edits PATH", tone: info}}
  - caption: "lib/pythonX.Y/site-packages/ starts empty. By default the environment is isolated: only what you install here is importable."
    mark: {py: muted, act: muted, site: {text: empty, tone: muted}}
  - caption: "python3 -m pip install requests puts the package in site-packages, and any command it ships in bin/ with a #! line naming this venv's python."
    add: [pkg, tool]
    mark: {site: {text: "1 package", tone: ok}, pkg: {text: installed, tone: ok}, tool: {text: "#! .venv/bin/python", tone: info}}
  - caption: "The result: the system Python is untouched. Delete .venv and recreate it whenever you like; the docs call an environment disposable."
    mark: {root: {text: disposable, tone: ok}}
```

Three facts from the `venv` documentation matter later:

- You don't have to activate: `.venv/bin/python report.py` uses the environment directly.
- Environments are not portable, because their scripts' `#!` lines hold absolute paths; you recreate one instead of moving it.
- The folder stays out of Git. Keep a `requirements.txt`, written by `python3 -m pip freeze`, and rebuild with `python3 -m pip install -r requirements.txt`.

**Why `sudo pip install` is refused.** Since Debian 12, the Debian wiki says, calling pip in the system Python triggers `error: externally-managed-environment`, and this is normal. It comes from PEP 668.

A distribution puts a file named `EXTERNALLY-MANAGED` in its Python's standard library folder. Outside a virtual environment, an installer such as pip looks for that file and, if it is there, refuses to install and prints the message the file holds. PEP 668 explains why: a `sudo pip` upgrade or uninstall can remove packages that the system's package manager installed and its tools depend on.

**Why refuse, and not just warn?** Two programs both believed that they owned the same folder. The system's package manager keeps a record of every file it installed. The Python installer can replace or delete one of those files without telling it.

After that, PEP 668 says, it may not be possible to repair the system with the software left on it ([PEP 668](https://peps.python.org/pep-0668/)). A warning that scrolls past is a poor guard against that. The refusal is a choice made by the distribution, not by Python: a Python that you build yourself carries no such mark, and behaves as it always did.

The PEP's Debian example message begins "To install Python packages system-wide, try apt install". There are three good answers, and one bad one:

- **The distribution's package.** If the library is packaged, `apt install python3-xyz` (the PEP's example name) installs it for the system Python, with the distribution's security updates: the right answer for a script root runs from a timer.
- **A virtual environment**, for anything else your script needs.
- **pipx**, which the Debian wiki suggests for installing a Python *application*: it makes a virtual environment per application for you.
- **`--break-system-packages`** overrides the refusal. The wiki allows it only "If you are certain in what you're doing". On a server, it is the wrong answer.

The PEP's check applies only outside a virtual environment, so the same `pip install` succeeds once `.venv` is active.

<details class="deeper"><summary>Going deeper: system site packages and where packages land</summary>

`python3 -m venv --system-site-packages .venv` gives the environment access to the system's own `site-packages` as well; `pyvenv.cfg` then records `include-system-site-packages = true`. It is useful when most libraries come from the distribution and only a few are missing: `py-primer` shows the PYITE controller built this way.

The Debian wiki also notes that Debian's packaged Python modules go into `dist-packages`, not `site-packages`, and that `/usr/` is reserved for files from Debian packages, while locally installed files go to `/usr/local/`. PEP 668 recommends exactly that split: one path for the distribution's packages and another for the local administrator's.

To check from inside Python whether you are in a virtual environment, the `venv` documentation says `sys.prefix != sys.base_prefix` is enough.

</details>

```quiz
question: "A script that root runs from a systemd timer needs a library. On Debian 12, sudo pip install refuses with externally-managed-environment. What should you check first?"
choices:
  - text: "Whether Debian packages the library, so apt can install it for the system Python with security updates"
    correct: true
    why: "The refusal's own message starts with apt install. A distribution package is updated with the system and suits a script that root runs unattended."
  - text: "Whether pip needs more permissions, for example with sudo -H"
    why: "The refusal is not about permission. pip found the EXTERNALLY-MANAGED marker and declined on purpose."
  - text: "Whether --break-system-packages works"
    why: "It does install, which is the danger: a pip upgrade can replace or remove packages Debian's own tools depend on."
```

## The core language for a short script

**The plain idea.** A short administration script needs only a handful of Python's features: names for values, lists and dictionaries to hold them, `if` to decide, `for` and `while` to repeat, functions to name a job, and f-strings (text with values filled in) to print results.

**Indentation is the structure.** Where bash ends a block with `fi` or `done`, Python uses indentation: the tutorial says it is Python's way of grouping statements. A line ending in a colon opens a block, and every line of the block is indented by the same amount.

**Why Python does it this way.** In most languages, the brackets tell the computer where a block ends, while the indentation tells the reader. When the two disagree, the reader is fooled. Python's documentation shows a fragment of C where a line looks as if it belongs to the if, and doesn't. With no brackets, there is only one signal, and both sides read the same one ([Python, design and history](https://docs.python.org/3/faq/design.html)). The cost is that invisible characters now matter. A line pasted from a web page with the wrong spaces can stop a script.

**Values and types.** `limit = 90` stores a whole number (`int`). `path = "/var"` stores text (`str`), `ratio = 0.5` a decimal number (`float`), `ok = True` a truth value (`bool`), and `None` means "nothing here". Unlike bash, where every variable is text, Python keeps the type, so `"2" + 2` is an error: the tutorial shows it raising `TypeError: can only concatenate str (not "int") to str`. `int("2")` turns text into a number.

**Why an error is better than a guess.** When you add a number to a piece of text, there are two reasonable readings: join them, or do the sum. Bash picks one from the way you wrote the line, and never mentions it. That is how the disk alert in the conditions lab came to believe that 9 is more than 80. Python stops and asks you to say which you meant. It feels fussy on the first day, and it saves you on the day a file contains "n/a" where you expected a number.

**Lists and dictionaries.** A list holds values in order; a dictionary looks values up by a key:

```text
paths = ["/", "/var", "/home"]
server = {"name": "srv1", "role": "web", "disks": ["/", "/var"]}
print(paths[0], server["name"], len(server["disks"]))
```

- `paths[0]` is the first item, `"/"`: lists count from 0.
- `server["name"]` looks up the key `"name"`; a missing key raises `KeyError`.
- `server["disks"]` is a list inside a dictionary, the nesting bash arrays can't do.

**Decisions and loops.**

```text
for path in paths:
    if path == "/":
        continue
    print(path)

tries = 0
while tries < 3:
    tries = tries + 1
```

- `for path in paths:` runs the block once per item, in order, with `path` set to each.
- `if path == "/":` tests a condition; `==` compares, `=` assigns. `elif` and `else` add more branches, and the tutorial notes that an `if` … `elif` chain replaces bash's `case`.
- `continue` skips to the next item; `break` leaves the loop.
- `while tries < 3:` repeats the block as long as the condition is true.

**Functions and f-strings.**

```text
def percent(used, total):
    """Return used as a percentage of total."""
    return used / total * 100

print(f"{path:10} {percent(45, 60):5.1f}%")
```

- `def` introduces a function, followed by its name and its parameters, here `used` and `total`.
- The triple-quoted string is a docstring, saying what the function does.
- `return` hands back any value, a number, a list or a dictionary, where a bash function returns only an exit status.
- `f"..."` is a formatted string literal, or f-string: each `{expression}` inside is replaced by its value.
- `:10` after an expression pads it to at least 10 characters, which lines up columns; `:5.1f` prints a decimal number 5 characters wide with 1 digit after the point.

**Why there are several ways to do this.** You will meet two older styles in scripts found online, one with percent signs and one with a method called format. They still work. The f-string was added because the older ways were judged error-prone, inflexible or cumbersome ([PEP 498](https://peps.python.org/pep-0498/)). The value sits in the text exactly where it will be printed, so you can't get the order wrong.

```quiz
question: "A bash function hands its result back by printing it, and the caller captures it with $( ). What does a Python function do instead, and why does it matter in a report script?"
choices:
  - text: "It returns a value with return, such as a dictionary, so the caller gets structured data without parsing text"
    correct: true
    why: "return can hand back any value. The caller reads row[\"percent\"] directly instead of cutting a field out of printed text."
  - text: "It also prints, and the caller reads the printed text"
    why: "It can print, but the result then needs parsing again. Returning the value avoids that."
  - text: "It can only return an exit status, like bash"
    why: "That is bash's rule. A Python function returns any object; the exit status is set separately, by sys.exit."
```

## Exceptions and reading a traceback

**The plain idea.** When something goes wrong while Python runs, it raises an exception: an error with a type and a message. If nothing handles it, Python stops and prints a traceback, a report of where the program was when the error happened.

A traceback is like a parcel's tracking trail, from the depot to the stop where delivery failed; the last stop matters first. The analogy stops at history: a traceback shows only the calls still open at the moment of the error, not every place the program had been.

**Why exceptions exist.** An exit status is easy to ignore: if you don't check it, nothing happens, and the script carries on with bad data. An exception turns that round. If you do nothing, the script stops. You have to write code to make it *continue*. One of Python's guiding lines says it in five words: "Errors should never pass silently" ([PEP 20](https://peps.python.org/pep-0020/)).

The price shows up as traceback pages in front of users. A script meant for colleagues should catch the failures it expects, such as a missing file, and explain them in one sentence.

**Reading it.** The Python tutorial shows this one, from typing a name that was never defined:

```text
Traceback (most recent call last):
  File "<stdin>", line 1, in <module>
    4 + spam*3
        ^^^^
NameError: name 'spam' is not defined
```

Read it from the bottom up:

- `NameError: name 'spam' is not defined` is the last line, and the tutorial says the last line indicates what happened: the exception's type, then its message.
- `4 + spam*3` is the source line that raised it, and `^^^^` marks the part where Python found the error.
- `File "<stdin>", line 1, in <module>` names the file, the line number and the function. `<stdin>` means typed at the prompt; in a script you see the file's path. `<module>` means the top level of the file, outside any function.
- `Traceback (most recent call last):` says the list runs from the outermost call down to the innermost, so in a script with functions, the last `File` line is where it broke and the lines above show who called it.

**Why the little arrows are there.** A long line may hold several things that can fail. Before PEP 657, the traceback named the line and left you to guess which part. Its authors show a line with four lookups in a row, where any one could have returned the empty value. With the marks, Python points at the one that was ([PEP 657](https://peps.python.org/pep-0657/)). On a server with an older Python you won't see them, so don't be surprised if the same script gives a plainer report there.

A `SyntaxError` is different: Python finds it before the script runs at all. The tutorial warns that the arrows show where the error was *detected*, which "is not always the place that needs to be fixed". Its example misses a colon on the line before the arrow.

**Handling an exception.** `try` runs a block; if an exception of the named type is raised inside it, the `except` block runs instead of the program stopping:

```text
try:
    total, used, free = shutil.disk_usage(path)
except FileNotFoundError:
    log.error(f"no such path: {path}")
    return 1
else:
    print(used)
finally:
    print("checked", path)
```

- `try:` runs the block. If nothing is raised, the `except` blocks are skipped.
- `except FileNotFoundError:` runs only for that type, which the exceptions documentation describes as a file or directory that "doesn't exist". Any other exception passes on, and if nothing handles it, the script stops with a traceback.
- `else:` runs only if the `try` block raised nothing.
- `finally:` runs last, whether or not an exception was raised.

Catch only the exceptions you can act on. An `except` with no type hides every bug, even your own typing mistakes.

**Why there is a type for "file not found" at all.** For a long time there was only a general operating-system error with a number inside it. To handle a missing file, you had to look up the right number and test for it. Looking up and testing numbers was tiresome, and code that skipped it caught every kind of error, so a permission problem could be mistaken for a missing file.

PEP 3151 describes this and adds the narrow types you see here ([PEP 3151](https://peps.python.org/pep-3151/)). Python's style guide adds one more reason to avoid the bare form: it also catches the signal sent by Ctrl-C, so the script becomes hard to stop ([PEP 8](https://peps.python.org/pep-0008/)).

**Exit status.** A script tells the shell how it ended with `sys.exit()`. The `sys` documentation says 0 is success and any other number is abnormal termination, and that Unix programs generally use 2 for command-line syntax errors and 1 for all other errors. `sys.exit("message")` prints the message to standard error and exits with 1. A script that stops on an unhandled exception also ends with a non-zero status, so a systemd timer or `&&` in bash sees the failure.

```quiz
question: "A traceback has five File lines. The first names main() in report.py, the last names a line inside a library's file, and the bottom line says KeyError: 'percent'. Where do you start looking?"
choices:
  - text: "At the bottom line, then up the File lines to the last one in your own code, which passed the library the data"
    correct: true
    why: "The last line says what happened. The innermost line in your own file usually shows the call that sent the bad or missing data."
  - text: "At the first File line, because that is where the error happened"
    why: "Most recent call last: the first line is the outermost call, main(). The error happened at the bottom."
  - text: "In the library, because the last File line is there"
    why: "That is where the exception was raised, but a KeyError usually means the dictionary your code built lacks the key."
```

## The standard library for administrators

**The plain idea.** Most of what an administration script does, Python already ships: paths and files, running commands, options, JSON and CSV, log messages, disk space and environment variables. You `import` the module and use it; nothing is installed.

**Why so much is included.** The Python community calls this "batteries included": you should be able to unpack the language and start working, without hunting for parts ([PEP 206](https://peps.python.org/pep-0206/)). For an administrator, the benefit goes beyond convenience. A script that uses only the standard library needs no virtual environment and no installer. It runs on a server with no internet access, and its libraries are updated along with Python itself. The other side is that a standard library changes slowly, so the best-known tool for a job is sometimes a separate package.

**Paths and files: `pathlib`.** `pathlib` offers "classes representing filesystem paths":

- `Path("/etc") / "ssh"` joins parts with `/`.
- `.exists()`, `.is_dir()` and `.is_file()` answer questions about the path.
- `.read_text()` returns the file's text, and `.stat().st_size` its size in bytes.
- `.name`, `.suffix` and `.parent` give its last part, extension and folder.
- `.glob("*.log")` lists matching files.
- `.mkdir(parents=True, exist_ok=True)` behaves like `mkdir -p`.

**Running commands: `subprocess.run`.** This is the bridge back to the commands you know:

```text
result = subprocess.run(["ls", "-l", path], check=True, capture_output=True, text=True)
print(result.returncode, result.stdout)
```

- `["ls", "-l", path]` is the command as a list, one item per word. The documentation prefers a list because the module then handles quoting, so a path with spaces stays one argument.
- `check=True` raises `subprocess.CalledProcessError` if the command exits with a non-zero status. Without it, a failed command is silently ignored.
- `capture_output=True` collects standard output and standard error; `text=True` makes them text, not bytes.
- `result` is a `CompletedProcess`: `.args` is the command, `.returncode` its exit status, `.stdout` and `.stderr` the captured output. A negative `returncode` such as -9 means the child was ended by that signal.

You will still see older functions for starting programs in scripts online. Some of them passed the command through a shell without saying so. Prefer the one shown here.

<details class="deeper"><summary>Going deeper: timeouts and missing programs</summary>

Add `timeout=30` to stop waiting after 30 seconds: the child is killed and `subprocess.TimeoutExpired` is raised. A program that doesn't exist raises `OSError`, which the documentation names as the most common exception here.

</details>

<details class="deeper"><summary>Going deeper: what subprocess replaced</summary>

Python once had a whole collection of functions for starting programs, each with its own gaps, and some of them passed the command through a shell without saying so. Peter Astrand's proposal replaced them with a single module. Among his reasons were that a command started through a shell can be disastrous when its arguments hold special characters, and that a good module makes Python a better replacement for over-complicated shell scripts ([PEP 324](https://peps.python.org/pep-0324/)).

</details>

```show
title: subprocess.run, the child and what comes back
text: "Step through one call that works and one that fails, as the subprocess documentation describes them."
simplifies: "The fork and exec inside subprocess are one message; the exit statuses are ls(1)'s documented ones, not a measured run."
scene:
  type: ladder
  from: "Python 3 docs: subprocess.run, CompletedProcess, CalledProcessError; ls(1) Exit status"
  parties: [{script: "report.py"}, {run: "subprocess.run"}, {child: "child: ls -l"}]
simulate:
  - caption: "The script calls run with a list of words, check=True and capture_output=True. No shell is started: the words go to ls exactly as written."
    send: [{from: script, to: run, label: "run([\"ls\", \"-l\", path], check=True)"}]
  - caption: "run starts ls as a child process, with pipes connected to its standard output and standard error."
    send: [{from: run, to: child, label: "start ls -l /var/log, pipes attached"}]
  - caption: "ls writes its listing into the pipe and exits. ls(1) says 0 means OK."
    send: [{from: child, to: run, label: "stdout: the listing"}, {from: child, to: run, label: "exit status 0", at: 0.8}]
    mark: {child: {text: "exit 0", tone: ok}}
  - caption: "run waits for the child, then returns a CompletedProcess: returncode 0 and the captured stdout, ready to use."
    send: [{from: run, to: script, label: "CompletedProcess(returncode=0)"}]
    mark: {script: {text: "result.stdout", tone: ok}}
  - caption: "Second call, with a path that doesn't exist. ls writes an error to standard error and exits 2: in ls(1), serious trouble, such as an argument it cannot access."
    send: [{from: script, to: run, label: "run([\"ls\", \"-l\", missing], check=True)"}, {from: child, to: run, label: "exit status 2", at: 0.8}]
    mark: {child: {text: "exit 2", tone: bad}}
  - caption: "Because check=True, run raises CalledProcessError, carrying the exit code and the captured stderr. Without check, the script would carry on as if ls had worked."
    send: [{from: run, to: script, label: "raise CalledProcessError (2)", color: "#e03131"}]
    mark: {script: {text: "except or stop", tone: warn}}
```

**Why `shell=True` is risky.** With `shell=True`, the command is one string that a shell reads, so the shell's special characters, such as `;`, `|` and `$( )`, take effect. The documentation says it is then the program's responsibility to quote everything, to avoid shell injection. If a path from a web form or a file name contains a `;` and another command, the shell runs that command too.

With a list and no shell, the documentation says "all characters, including shell metacharacters, can safely be passed": the `;` is just part of the file name. Keep `shell=True` for fixed strings you wrote yourself, if at all.

**Options: `argparse`.** `argparse` "makes it easy to write user-friendly command-line interfaces": it parses `sys.argv`, writes `--help`, and on invalid arguments prints a message to standard error and exits with status 2.

**Why this module and not an older one.** Python already had two modules for options. They handled options only, and left you to deal with the other arguments, such as file names, by hand. Because this one knows about both, it can also write a better help text ([PEP 389](https://peps.python.org/pep-0389/)).

<details class="deeper"><summary>Going deeper: where argparse came from</summary>

It began as a separate package, and was added to the standard library in versions 2.7 and 3.2 ([PEP 389](https://peps.python.org/pep-0389/)).

</details>

**Data: `json` and `csv`.** `json.load(f)` reads a JSON file into Python values: an object becomes a `dict`, an array a `list`, `true` becomes `True` and `null` becomes `None`. `json.dumps(data, indent=2)` writes them back as indented text. A file that isn't valid JSON raises `json.JSONDecodeError`, a kind of `ValueError`. `csv.DictWriter` writes a list of dictionaries as a CSV file, one column per key.

**Two formats with very different manners.** JSON came out of JavaScript, and it has a written standard that says exactly what is allowed ([Request for Comments (RFC) 8259 §1](https://www.rfc-editor.org/rfc/rfc8259.html#section-1)). If a file breaks the rules, the reader refuses it, and you find out at once.

CSV grew up between spreadsheet programs. It was in wide use for years before anybody wrote it down formally ([RFC 4180 §1](https://www.rfc-editor.org/rfc/rfc4180.html#section-1)), so files differ in their separators, quotes and line endings. A CSV file rarely fails to load. More often it loads *wrongly*, with a column shifted by a comma inside a name.

**Messages: `logging`.** The logging guide says to use `print()` for a script's ordinary output, and a logger for events: `info()` for normal operation, `warning()` for something unexpected that the script survives, `error()` for a failure. The levels, in order, are `DEBUG`, `INFO`, `WARNING`, `ERROR` and `CRITICAL`, and the default is `WARNING`, so `info()` messages are hidden until you call `logging.basicConfig(level=logging.INFO)`. Log output goes to standard error, apart from the report on standard output.

**Why not simply print everything?** Think of the person who runs your script from a timer. On a normal night they want silence, and on a bad night they want every detail. With printed lines, you would have to edit the script to change that. With levels, the script always *says* everything, and a setting decides how much is *heard*. The proposal that brought logging into Python hoped for something else too: if everybody uses one mechanism, the messages of several libraries can be read together as one log ([PEP 282](https://peps.python.org/pep-0282/)).

**The system: `shutil.disk_usage`, `sys.argv`, `sys.exit`.** `shutil.disk_usage(path)` returns the total, used and free space of the file system that holds `path`, in bytes. `sys.argv` is the command line, and `sys.exit()` ends with a status.

<details class="deeper"><summary>Going deeper: CSV details, shutil and the environment</summary>

`csv.DictWriter` takes the column order as `fieldnames`; `csv.DictReader` reads a file back, a dictionary per row, keyed by the header line. The `csv` documentation says to open those files with `newline=''`.

`shutil.which("ls")` finds a program on `PATH`; `shutil.copy2` copies a file with its metadata, and `shutil.rmtree` deletes a whole directory tree. `os.environ` is a dictionary of the environment, so `os.environ.get("HOME")` reads a variable; the `os` documentation says changes you make to it reach the programs you start afterwards.

</details>

```quiz
question: "A script runs subprocess.run([\"systemctl\", \"restart\", name]) without check=True, then prints \"restarted\". The restart fails. What does the script do, and how do you see it?"
choices:
  - text: "It prints restarted anyway; only result.returncode, which nobody read, shows the failure"
    correct: true
    why: "Without check, run returns normally whatever the exit status. Add check=True, or test result.returncode yourself."
  - text: "It stops with a traceback, because systemctl failed"
    why: "That happens only with check=True, which raises CalledProcessError. By default run doesn't raise for a non-zero status."
  - text: "It stops, because the script's exit status follows the last command, like set -e"
    why: "Python has no set -e. A child's exit status is just a number in the result until your code looks at it."
```

## A worked example: a disk-usage report

**The plain idea.** Put the pieces together in a script an administrator would really keep: give it some paths, it prints how full each file system is, warns about the ones over a limit, and exits non-zero if any is, so a timer or monitoring check notices.

It is the same idea as the `check-disk.sh` from `bash-primer`, now with options, a JSON mode and clear errors. The analogy with that bash script stops at the measuring: here Python asks for the numbers directly with `shutil.disk_usage`, instead of cutting fields out of another program's printed text.

**Why asking beats cutting.** The bash version runs a program that prints a table meant for people, and then cuts a number out of it. If a later version of that program adds a column, or a translation changes a heading, the cut lands in the wrong place, and the script still produces a number. The Python version asks the operating system directly and gets three numbers back. There is no table to misread.

**Part 1: the top of the file.**

```text
#!/usr/bin/env python3
"""Report how full the file system of each path is."""
import argparse
import json
import logging
import shutil
import sys

log = logging.getLogger(__name__)
```

- The `#!` line and the docstring are as above.
- Each `import` loads a standard library module, so no virtual environment is needed.
- `log` is a logger named after the module, `getLogger(__name__)`, as the logging guide recommends.

**Part 2: one function, one job.**

```text
def usage(path):
    """Return the usage of the file system that holds path."""
    total, used, free = shutil.disk_usage(path)
    return {"path": path, "used": used, "total": total,
            "percent": round(used / total * 100, 1)}
```

- `shutil.disk_usage(path)` returns three numbers in bytes, and `total, used, free = …` unpacks them into three names at once.
- It returns a dictionary; `round(…, 1)` keeps one digit after the point.
- If `path` doesn't exist, `disk_usage` raises `FileNotFoundError`, and the caller decides what to do.

**Part 3: the options.**

```text
def main():
    parser = argparse.ArgumentParser(description="Report disk usage per path.")
    parser.add_argument("paths", nargs="+", help="paths to check")
    parser.add_argument("--limit", type=int, default=90, help="warn above this percent")
    parser.add_argument("--json", action="store_true", help="print JSON")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(levelname)s: %(message)s")
```

- `description=` is the first line of the generated `--help`.
- `"paths", nargs="+"` is a positional argument that collects one or more values into a list; with none, argparse prints an error and exits with status 2.
- `--limit` is an option: `type=int` turns the text into a number and rejects anything else, `default=90` applies when it is left out, and `help=` describes it in `--help`.
- `--json` with `action="store_true"` is an on/off switch: `True` when given, `False` when not.
- `parse_args()` reads `sys.argv`; the results are `args.paths`, `args.limit` and `args.json`.
- `basicConfig` sets the level to `INFO` and the format to `LEVEL: message`, before anything is logged, as the guide requires.

**Part 4: the work, and the exit status.**

```text
    rows, status = [], 0
    for path in args.paths:
        try:
            row = usage(path)
        except OSError as err:
            log.error(f"cannot check {path}: {err}")
            status = 1
            continue
        rows.append(row)
        if row["percent"] > args.limit:
            log.warning(f"{path} is {row['percent']}% full")
            status = 1
    if args.json:
        print(json.dumps(rows, indent=2))
    else:
        for row in rows:
            print(f"{row['path']:20} {row['percent']:5.1f}%")
    return status

if __name__ == "__main__":
    sys.exit(main())
```

- `rows, status = [], 0` starts an empty list and a status of 0, success; `rows.append(row)` adds to the list.
- `except OSError as err:` catches `FileNotFoundError`, `PermissionError` and the other operating-system errors, and names the exception `err` so the message can include it. The path is skipped with `continue`; the others are still checked.
- The `if` compares the percentage with the limit and logs a warning. Both failures set `status = 1`, Python's convention for "an error other than bad syntax".
- `json.dumps(rows, indent=2)` prints indented JSON for programs; otherwise an f-string prints columns for people.
- `sys.exit(main())` passes `main`'s return value to the shell as the exit status.

You would run it as `./disk_report.py / /var --limit 80`. Warnings and errors go to standard error, the report to standard output, so `./disk_report.py --json / > usage.json` saves only the JSON. The systemd timer in `bash-scripts-automation` could run it just as it runs a bash check.

```quiz
question: "disk_report.py is run as ./disk_report.py / /nosuch. /nosuch doesn't exist and / is under the limit. What happens?"
choices:
  - text: "It logs an error for /nosuch, still reports /, and exits with status 1"
    correct: true
    why: "The except block logs the error, sets status 1 and continues, so / is still checked and printed."
  - text: "It stops with a FileNotFoundError traceback before checking /"
    why: "That would happen without the try/except. Here the exception is caught, because FileNotFoundError is a kind of OSError."
  - text: "It exits with status 2, because a path was wrong"
    why: "2 comes from argparse when the command line itself is invalid. A path that is valid text but missing on disk is the script's own error, 1."
```

## What goes wrong and how you'd see it

**The plain idea.** Most failures of a new Python script fall into a few families. Each leaves a recognizable mark: a type name on a traceback's last line, or an exit status that doesn't match what happened.

- **Indentation errors.** A block indented by a different amount, or a tab in one line and spaces in the next, stops the script before it runs. You see `IndentationError`, or `TabError` for mixed tabs and spaces, with the line number. Set your editor to insert spaces.
- **A module found in one Python but not another.** You installed a package in `.venv`, and the script works in your shell. Then root's cron, a scheduler, runs it with `/usr/bin/python3`, or with `#!/usr/bin/env python3` on a `PATH` without `.venv/bin`, and it fails with `ModuleNotFoundError`, which the documentation describes as raised "when a module could not be located".
  - To see which interpreter runs, have the script log `sys.executable`, the interpreter's path.
  - The fix is to name the interpreter: put `/path/to/.venv/bin/python` in the `#!` line or the timer's command.
- **A failed command nobody checked.** `subprocess.run` without `check=True` returns normally whatever the exit status. The script reports success and exits 0. You see it only in the result's `returncode`, or later, in the damage.
- **Your file shadows a standard module.** A script named `json.py` or `logging.py`, or a file of that name in the script's folder, is imported instead of the standard module, because the script's folder comes first on `sys.path`. You see an error about a name the real module has and your file lacks. Rename the file.
- **The wrong exit status.** A script that catches every exception and carries on exits 0, so the timer never reports a failure.

**What these five have in common.** In the first and the fourth, Python tells you something is wrong, and the message only needs reading. In the second, the script is fine and its surroundings are not. The third and the last are the dangerous pair, because the machine reports success. When a script "works" and yet the result is missing, suspect those two first, and look for the place where a failure was allowed to go by without a word.

```mermaid
flowchart TD
  F["the script failed"] --> R{"a traceback?"}
  R -- yes --> L["read the last line:<br/>the exception type"]
  L --> M{"ModuleNotFoundError?"}
  M -- yes --> I["check sys.executable:<br/>which Python ran it"]
  M -- no --> U["walk up the File lines<br/>to your own code"]
  R -- no --> S{"exit status 0<br/>but it did not work?"}
  S -- yes --> C["look for subprocess.run<br/>without check=True"]
```

```quiz
question: "A script works when you run it after source .venv/bin/activate, but the same script started by a systemd timer fails with ModuleNotFoundError: No module named 'requests'. What is the most likely cause?"
choices:
  - text: "The timer's environment has no .venv/bin on its PATH, so #!/usr/bin/env python3 finds the system Python, which lacks the package"
    correct: true
    why: "Activation changes only your shell's PATH. Name the venv's interpreter in the #! line or the unit's command."
  - text: "The package was uninstalled when the shell session ended"
    why: "Packages in a venv stay on disk. deactivate only resets your PATH; it removes nothing."
  - text: "systemd blocks Python modules for security"
    why: "systemd runs the command you give it. The module is missing from the interpreter that the command starts."
```

## Summary

- Bash suits small scripts that mostly run other commands. Move to Python when a script passes about 100 lines, needs complicated control flow, or has to handle nested data, JSON or CSV.
- The first line of a Python script finds python3 through the search path, so the interpreter that runs depends on the environment the script starts in.
- A file can be run as a script or imported as a module. The test on the special name variable runs the main function only when the file is run.
- Keep a script's extra packages in a virtual environment. Debian's own Python refuses a system-wide pip install, because it could break tools the system depends on.
- Python groups statements by indentation and keeps each value's type, so adding text to a number is an error and not a guess.
- Read a traceback from the bottom: the last line names the exception, and the lines above show the calls that led to it.
- Run commands with a list of arguments and ask for a check of the exit status. Passing a string through a shell lets special characters in a file name start other commands.
- End a script with a meaningful exit status, because a timer or another script sees nothing else. The most dangerous faults are those where the script fails and still reports success.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Interpreter | The program, python3, that reads Python code and carries it out | Concepts for this lesson |
| Module | A Python file whose functions another file can import | The interpreter, the shebang and modules |
| Standard library | The modules that come with Python itself | The standard library for administrators |
| Package | Code someone else published, installed with pip | Concepts for this lesson |
| PEP | Python Enhancement Proposal, a numbered document in which a change to Python is argued out | The interpreter, the shebang and modules |
| Virtual environment | A folder with its own Python and packages for one project | Virtual environments, pip and the distribution's packages |
| Externally managed | Marked by the distribution so that pip refuses to install outside a virtual environment | Virtual environments, pip and the distribution's packages |
| Dictionary | A collection that looks values up by a key | The core language for a short script |
| f-string | Text in which each expression in braces is replaced by its value | The core language for a short script |
| Exception | An error with a type and a message, which stops the program unless it is handled | Exceptions and reading a traceback |
| Traceback | The report of the calls still open when an unhandled exception stopped the program | Exceptions and reading a traceback |
| Shell injection | Special characters in the input making a shell run a command you didn't intend | The standard library for administrators |

## Check your understanding

1. A bash script has grown to 150 lines. It reads a JSON reply and keeps a list of servers with several facts each. How do you decide whether to rewrite it, and what in the task decides it?

   <details class="deeper"><summary>Answer</summary>

   The Google Shell Style Guide says to rewrite a script over 100 lines or with control flow that isn't straightforward. The deeper reason is the data: bash arrays are one-dimensional and bash has no JSON reader, while Python has nested lists and dictionaries and a standard `json` module.

   </details>

2. `pip install` works as you in a virtual environment, but `sudo pip install` of the same package refuses. Why the difference, and what are the good alternatives for a root script?

   <details class="deeper"><summary>Answer</summary>

   PEP 668's `EXTERNALLY-MANAGED` marker in the system Python's standard library folder makes pip refuse outside a virtual environment; inside one, the check doesn't apply. For a root script, prefer the distribution's `python3-…` package; otherwise use a virtual environment and name its interpreter in the `#!` line.

   </details>

3. How do you read a traceback to find the line of your own code that led to the error?

   <details class="deeper"><summary>Answer</summary>

   Start at the last line for the exception type and message. Then read the `File` lines upward, since the most recent call is last, until you reach the innermost one in your own file: that call usually passed the bad data.

   </details>

4. Why is `subprocess.run(["ls", "-l", path], check=True)` safer than `subprocess.run("ls -l " + path, shell=True)`?

   <details class="deeper"><summary>Answer</summary>

   With a list and no shell, every character of `path` reaches `ls` as part of one argument, so `;` or `$( )` can't start another command. `check=True` also turns a failed command into an exception instead of a status nobody reads.

   </details>

5. Your script ends with `sys.exit(main())`. What should `main()` return when one path was unreadable, and why does it matter to a systemd timer?

   <details class="deeper"><summary>Answer</summary>

   A non-zero number, by convention 1 (2 is for command-line syntax errors). The timer and any `&&` in bash read only the exit status, so a script that returns 0 after a failure hides it.

   </details>

## Where you'll see this

- `bash-primer`: the `#!` line, processes and exit statuses that Python scripts share with bash.
- `bash-scripts-input-loops`: `getopts` and loops, the bash side of argparse and `for`.
- `bash-scripts-conditions`: tests and `case`, the bash side of `if` and `elif`.
- `bash-scripts-functions-errors`: functions, `set -euo pipefail` and `trap`, the bash side of exceptions.
- `bash-scripts-automation`: a check script run by a systemd timer, as a Python report could be.
- `bash-git`: keeping scripts in Git, where `.venv` stays out of the repository.
- `pkg-primer`: distribution packages and repositories, the `apt install python3-…` route.
- `pkg-reading-flatpak`: another way to ship software apart from the distribution's packages.
- `py-primer`: the Python course's first reading, with a real virtual environment.
- `py-reading-data-formats`: JSON and other data formats, from Python.
- `py-net-basics`: your first Python script, typed and run.
- `py-troubleshooting`: Python failures to diagnose hands-on.

## Reference

- [Google Shell Style Guide, Background: Which Shell to Use, When to use Shell](https://google.github.io/styleguide/shellguide.html): shell for small utilities and wrapper scripts, mostly calling other utilities, the 100-line and control-flow rule, "scripts grow" (When a bash script should become Python)
- [bash(1), Arrays](https://man7.org/linux/man-pages/man1/bash.1.html): "one-dimensional indexed and associative array variables" (When a bash script should become Python)
- [The Python Tutorial, §16.1.2 Executable Python Scripts](https://docs.python.org/3/tutorial/appendix.html): `#!/usr/bin/env python3`, first two characters, Unix line ending, `chmod +x` (The interpreter, the shebang and modules)
- [The Python Tutorial, §6 Modules](https://docs.python.org/3/tutorial/modules.html): module definition, `__name__` and `"__main__"`, the module search path with the script's folder first (The interpreter, What goes wrong)
- [Python documentation, Command line and environment](https://docs.python.org/3/using/cmdline.html): `-m`, `-c`, the script's folder added to `sys.path` (The interpreter, What goes wrong)
- [Python Standard Library: venv](https://docs.python.org/3/library/venv.html): `python -m venv`, `pyvenv.cfg` and its `home` key, `bin` and `lib/pythonX.Y/site-packages`, activation and `PATH`, no need to activate, `#!` lines of installed scripts, not portable, disposable, not in source control, `--system-site-packages`, `sys.prefix != sys.base_prefix` (Virtual environments)
- [Python Packaging User Guide: Install packages in a virtual environment using pip and venv](https://packaging.python.org/en/latest/guides/installing-using-pip-and-virtual-environments/): `.venv` in the project, `source .venv/bin/activate`, `python3 -m pip install`, `-r requirements.txt`, `pip freeze`, `deactivate`, exclude from version control (Virtual environments)
- [PEP 668: Marking Python base environments as "externally managed"](https://peps.python.org/pep-0668/): the `EXTERNALLY-MANAGED` file and its error message, installers refuse outside a virtual environment, the risk of `sudo pip`, `--break-system-packages`, the Debian example message, separate paths for distribution and local packages (Virtual environments)
- [Debian wiki: Python](https://wiki.debian.org/Python): `externally-managed-environment` since Debian 12, pipx, `--break-system-packages`, `dist-packages`, `/usr/` and `/usr/local/` (Virtual environments)
- [Debian package python3-venv](https://packages.debian.org/trixie/python3-venv): the `venv` module packaged separately (Virtual environments)
- [The Python Tutorial, §4 More Control Flow Tools](https://docs.python.org/3/tutorial/controlflow.html): `if`/`elif`/`else` as a substitute for `case`, `for`, `break`, `continue`, `def`, `return`, docstrings (The core language)
- [The Python Tutorial, §3 An Informal Introduction to Python](https://docs.python.org/3/tutorial/introduction.html): indentation groups statements, strings, numbers and lists (The core language)
- [The Python Tutorial, §7 Input and Output](https://docs.python.org/3/tutorial/inputoutput.html): f-strings and format specifiers, `with open`, `json.dump` and `json.load` (The core language, The standard library)
- [The Python Tutorial, §8 Errors and Exceptions](https://docs.python.org/3/tutorial/errors.html): syntax errors and their arrows, the example tracebacks, the last line says what happened, `try`, `except`, `else`, `finally`, `raise` (Exceptions and reading a traceback)
- [Python Standard Library: Built-in Exceptions](https://docs.python.org/3/library/exceptions.html): `IndentationError`, `TabError`, `ModuleNotFoundError`, `FileNotFoundError`, `PermissionError`, `KeyError`, `ValueError`, `SystemExit` (Exceptions, What goes wrong)
- [Python Standard Library: sys](https://docs.python.org/3/library/sys.html): `sys.exit` and exit status conventions (0, 1, 2), `sys.argv`, `sys.executable`, `sys.prefix` (Exceptions, The standard library, What goes wrong)
- [Python Standard Library: pathlib](https://docs.python.org/3/library/pathlib.html): `Path`, the `/` operator, `exists`, `is_dir`, `read_text`, `stat`, `glob`, `mkdir(parents=True, exist_ok=True)` (The standard library)
- [Python Standard Library: subprocess](https://docs.python.org/3/library/subprocess.html): `run`, a list of arguments preferred, `check`, `capture_output`, `text`, `CompletedProcess`, negative return codes, `CalledProcessError`, `timeout`, `OSError`, security considerations for `shell=True` (The standard library, What goes wrong)
- [ls(1)](https://man7.org/linux/man-pages/man1/ls.1.html): exit status 0, 1 and 2 (the subprocess.run card)
- [Python Standard Library: argparse](https://docs.python.org/3/library/argparse.html): `ArgumentParser`, `add_argument`, `nargs='+'`, `type`, `default`, `help`, `store_true`, `parse_args`, exit status 2 on invalid arguments (The standard library, A worked example)
- [Python Standard Library: json](https://docs.python.org/3/library/json.html): conversion table, `indent`, `JSONDecodeError` (The standard library, A worked example)
- [Python Standard Library: csv](https://docs.python.org/3/library/csv.html): `DictWriter`, `fieldnames`, `DictReader`, `newline=''` (The standard library)
- [Python Logging HOWTO](https://docs.python.org/3/howto/logging.html): when to use `print` or logging, the levels, default WARNING, `basicConfig` before logging, output to standard error, `getLogger(__name__)` (The standard library, A worked example)
- [Python Standard Library: shutil](https://docs.python.org/3/library/shutil.html): `disk_usage`, `which`, `copy2`, `rmtree` (The standard library, A worked example)
- [Python Standard Library: os](https://docs.python.org/3/library/os.html#os.environ): `os.environ`, `getenv`, changes reaching child processes (The standard library)
- [Python documentation, General Python frequently asked questions](https://docs.python.org/3/faq/general.html): why Python was created, Amoeba and system administration, indentation taken from ABC (Introduction, When a bash script should become Python)
- [PEP 394, The "python" Command on Unix-Like Systems](https://peps.python.org/pep-0394/): scripts and distributions using the name with the version number (The interpreter)
- [PEP 405, Python Virtual Environments](https://peps.python.org/pep-0405/): virtualenv before it and the reasons for building the idea into Python (Virtual environments, fold)
- [Python documentation, Design and History frequently asked questions](https://docs.python.org/3/faq/design.html): why indentation groups statements (The core language)
- [PEP 498, Literal String Interpolation](https://peps.python.org/pep-0498/): why f-strings were added (The core language)
- [PEP 20, The Zen of Python](https://peps.python.org/pep-0020/): errors should never pass silently (Exceptions)
- [PEP 657, Fine-Grained Error Locations in Tracebacks](https://peps.python.org/pep-0657/): the marks under the failing part of a line (Exceptions)
- [PEP 3151, Reworking the OS and IO Exception Hierarchy](https://peps.python.org/pep-3151/): why narrow types such as the missing-file error were added (Exceptions)
- [PEP 8, Style Guide for Python Code](https://peps.python.org/pep-0008/): the bare except clause (Exceptions)
- [PEP 206, Python Advanced Library](https://peps.python.org/pep-0206/): the "batteries included" philosophy (The standard library)
- [PEP 324, subprocess, New Process Module](https://peps.python.org/pep-0324/): the older functions it replaced, and no hidden shell (The standard library and its fold)
- [PEP 389, argparse, New Command Line Parsing Module](https://peps.python.org/pep-0389/): why the two older modules were not enough, and its history (The standard library and its fold)
- [PEP 282, A Logging System](https://peps.python.org/pep-0282/): one shared logging mechanism (The standard library)
- [RFC 8259 §1](https://www.rfc-editor.org/rfc/rfc8259.html#section-1): JSON's origin in JavaScript and its written rules (The standard library)
- [RFC 4180 §1](https://www.rfc-editor.org/rfc/rfc4180.html#section-1): CSV in long use before it was formally documented (The standard library)
