# Shell variables, the environment and PATH

## Before you start

- `basics-linux-scripting`: `NAME=value`, `$NAME` and quoting.
- `shell-environment-docs`: `type`, and builtins (commands built into `bash`).

## Scenario

You can now find the documentation for anything on `srv1`. Two small problems are waiting there. A script called `greet` doesn't see a setting you give it. And `report` prints numbers from an old version, although the new one is installed. Both come down to two things: what a shell passes to the programs it starts, and how it finds them.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`. Every output below was captured on this lab's `srv1`.

**What's real here.** `srv1` is a container: a walled-off part of the lab's virtual machine with its own files, users and programs, running a real Debian 13 system. The shell is the real `bash`, so everything in this lab behaves exactly as on a full server. Only the two programs are stand-ins made for the lab: `greet` and `report` are tiny scripts, put there when the lab started, in place of the real programs you would meet at work.

## Concepts for this lab

### Two kinds of variable

Lab `basics-linux-scripting` set variables with `NAME=value` and read them with `$NAME`. Such a variable lives inside one running shell, like a note on your own desk. It is a **shell variable**.

Every running program is a **process**. When your shell starts a program, the new process is its **child**, and your shell is the child's **parent**.

Every process also carries an **environment**: a list of `NAME=value` strings it was given when it started (the environ(7) manual page). When the shell starts a program, it builds that list from its variables that are marked for **export**, and hands it over. The program gets a copy, like a photocopy of the notes you chose to share. Two things follow:

- A variable you didn't export never reaches the program.
- The program can change its copy, but your shell never sees the change. Nothing flows back from a child to its parent.

| Command | Does |
|---|---|
| `export NAME` or `export NAME=value` | marks a shell variable for the environment of every program started from now on |
| `declare -p NAME` | shows one variable and its flags: `--` plain, `-x` exported |
| `env`, `printenv NAME` | print the environment this shell passes on |
| `NAME=value command` | puts `NAME` in that one command's environment only |
| `unset NAME` | removes the variable |

By habit, environment variables have names in capitals (`HOME`, `PATH`, `EDITOR`), and your own shell variables are in lower case, so you don't overwrite one by accident.

### How a command name becomes a file

When you type `report`, bash has to turn that word into something it can run. If the first word of a command has no slash, bash looks for it in this order (bash manual, "Command Search and Execution"):

1. a function with that name (a named group of commands defined in the shell; the next lab makes one);
2. a builtin (lab `shell-environment-docs`);
3. a path remembered in its **hash table** from an earlier search (Part 3);
4. each directory listed in the variable `PATH`, left to right, taking the first executable file with that name (a file with execute permission, the `x` in `ls -l`).

If nothing is found, bash prints `command not found`, and the command's exit status (the number every command returns; 0 means success) is 127. A word with a slash, such as `./report` or `/usr/bin/report`, is never searched for: bash runs that exact file.

`PATH` is one string, with the directories separated by colons. The order matters: the first match wins, and later directories are never looked at.

## Part 1 — What a program inherits

### The idea

`/usr/local/bin/greet` is a tiny script that prints the variable `OFFICE`:

```bash on:srv1
cat /usr/local/bin/greet
```

```text
#!/bin/sh
# greet: says which office it runs in, from the environment variable OFFICE.
echo "greet: OFFICE is '${OFFICE}'"
```

The first line, starting `#!`, names the program that runs the script: here `sh`, a shell of its own. So `greet` runs as a separate process, a child of your shell. It sees only what your shell put in its environment.

### See it

Set the variable the way `basics-linux-scripting` taught, and run `greet`. The last two lines then ask your shell about the variable:

```bash on:srv1
OFFICE=hq
echo $OFFICE
greet
declare -p OFFICE
env | grep OFFICE
```

```text
hq
greet: OFFICE is ''
declare -- OFFICE="hq"
```

Line by line:

- `hq`: your shell knows `OFFICE`.
- `greet: OFFICE is ''`: but `greet` saw nothing; the two quotes have nothing between them.
- `declare -- OFFICE="hq"`: the flags `--` mean a plain shell variable, not exported.
- No line at all for `env | grep OFFICE`: `env` printed the environment your shell hands to programs, and `grep` found no `OFFICE` in it.

Two more things to try. First, `NAME=value command` gives one command a variable without changing your shell. Second, a child's change doesn't come back: `bash -c '…'` starts a new `bash` as a child, runs the quoted text in it, and exits.

```bash on:srv1
OFFICE=branch greet
echo $OFFICE
bash -c 'OFFICE=moved; echo "child: $OFFICE"'
echo "parent: $OFFICE"
```

```text
greet: OFFICE is 'branch'
hq
child: moved
parent: hq
```

`greet` got `branch` for that one run, and your shell still says `hq`. The child `bash` changed its own copy to `moved`, and the parent still says `hq`.

**Predict.** After `export OFFICE`, what will `declare -p OFFICE` print, and will `greet` see `hq`?

**Task 1.** Export `OFFICE` with the value `hq`, check it, and save what `greet` prints into `/root/answers/greet`. The `>` sends `greet`'s output into the file instead of the screen, and `cat` shows the file:

```bash on:srv1
export OFFICE=hq
declare -p OFFICE
env | grep OFFICE
greet > /root/answers/greet
cat /root/answers/greet
```

### What happened

```text
declare -x OFFICE="hq"
OFFICE=hq
greet: OFFICE is 'hq'
```

The flag is now `-x`, exported. `env` lists `OFFICE=hq`, and `greet` received it. Step through what changed inside your shell:

```show
title: "A child gets a copy of the exported variables"
text: "Step through the processes your bash starts in Part 1, and what each one holds in OFFICE."
simplifies: "Only OFFICE is drawn; each child also gets PATH, HOME and the other exported variables, and ends after one line."
scene:
  type: tree
  from: "shell-environment-variables, bash 5.2 on pyite/linux (README output)"
  nodes:
    - {id: bash, label: "your bash"}
    - {id: g1, parent: bash, label: "greet", hidden: true}
    - {id: g2, parent: bash, label: "OFFICE=branch greet", hidden: true}
    - {id: bc, parent: bash, label: "bash -c '…'", hidden: true}
    - {id: g3, parent: bash, label: "greet (after export)", hidden: true}
simulate:
  - caption: "OFFICE=hq sets a shell variable, kept in this shell only. declare -p OFFICE prints declare -- OFFICE=\"hq\": the flags -- mean it is not exported (not passed to children)."
    mark: {bash: {text: "OFFICE=hq, not passed on", tone: warn}}
  - caption: "greet runs as a child. Its environment is built from exported variables only, so it prints greet: OFFICE is ''."
    add: [g1]
    mark: {g1: {text: "OFFICE=''", tone: bad}}
  - caption: "OFFICE=branch greet puts OFFICE in that one child's environment. greet prints 'branch'; echo $OFFICE in your shell still prints hq."
    add: [g2]
    mark: {g2: {text: "OFFICE=branch", tone: info}}
  - caption: "A child bash sets its own copy to moved and prints child: moved. Back in your shell, echo prints parent: hq. Nothing flows back up."
    add: [bc]
    mark: {bc: {text: "OFFICE=moved", tone: muted}, bash: {text: "still OFFICE=hq", tone: warn}}
  - caption: "export OFFICE=hq sets the exported flag: declare -p now prints declare -x OFFICE=\"hq\". Nothing is sent yet."
    mark: {bash: {text: "OFFICE=hq, exported (-x)", tone: ok}}
  - caption: "The next greet gets a copy with OFFICE in it and prints greet: OFFICE is 'hq'. Export passes a setting down to every program started from now on, and only down."
    add: [g3]
    mark: {g3: {text: "OFFICE=hq", tone: ok}}
```

The export lasts as long as this shell. Close the terminal and it is gone. A terminal you open next to it never had it, because that terminal's shell isn't this shell's child. Making a setting permanent is the next lab's job.

This one-way copy explains two everyday surprises. A `cd` inside a script doesn't move your prompt. And a script that sets variables changes nothing for you, unless you read it into your own shell with `source FILE` (or `. FILE`). Then your shell runs the lines itself, with no child.

```quiz
question: "You run TZ=Asia/Tokyo date. What happens to TZ in your shell afterwards?"
choices:
  - text: "Nothing: TZ was put in date's environment only"
    correct: true
    why: "NAME=value before a command adds it to that command's environment and leaves the shell as it was."
  - text: "TZ is now set and exported in your shell"
    why: "Only an assignment on its own line changes the shell; one before a command doesn't."
  - text: "TZ is set in your shell but not exported"
    why: "The shell's variables don't change at all; echo $TZ prints what it printed before."
```

```quiz
question: "A script ends with export BACKUP_DIR=/srv/backup. You run ./setup.sh, then echo $BACKUP_DIR. What do you see?"
choices:
  - text: "An empty line, unless BACKUP_DIR was already set in your shell"
    correct: true
    why: "The script ran as a child; its export affected its own environment and its children, never its parent."
  - text: "/srv/backup, because export makes it global"
    why: "export passes a variable down to children, not up to the parent."
  - text: "/srv/backup, but only in new terminals"
    why: "New terminals aren't children of that script either."
```

## Part 2 — How `PATH` picks the file

### The idea

`report` should print the backup numbers. Instead:

```bash on:srv1
report
```

```text
report 1.0: (old copy, no backup data)
```

Someone once copied an early version into `/usr/local/bin` by hand, and the packaged 2.0 is in `/usr/bin`. Both files are named `report`. `PATH` decides which one a bare `report` means.

### See it

Print `PATH`, and list both files:

```bash on:srv1
echo $PATH
ls -l /usr/local/bin/report /usr/bin/report
```

```text
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
-rwxr-xr-x 1 root root 54 Dec 15 16:21 /usr/bin/report
-rwxr-xr-x 1 root root 56 Dec 15 16:21 /usr/local/bin/report
```

Split the first line at the colons and you get six directories, searched in that order. Both files are executable (the `x`s in `-rwxr-xr-x`), so either could run.

`/usr/local` comes before `/usr` on purpose. The Filesystem Hierarchy Standard keeps `/usr/local` for software installed by hand. Putting it first lets a local build replace the packaged version. That useful feature is what causes this bug. Running a file by its full path skips the search:

```bash on:srv1
/usr/bin/report
```

```text
report 2.0: 3 servers, all backed up
```

You can change `PATH` like any variable:

- `PATH="$PATH:/opt/office/bin"` adds a directory at the end, searched last;
- `PATH="/opt/office/bin:$PATH"` puts it first.

Always keep `$PATH` in the new value: `PATH=/opt/office/bin` alone would leave the shell unable to find `ls`.

**Predict.** `type -a report` lists every file `report` could mean. In what order will it list them, and which one is first?

**Task 2.** List every `report` on the `PATH`, then write the full path of the one that runs when you type `report` into `/root/answers/report-path`. Run the lines one at a time, and replace `FULL-PATH` with your answer in the second:

```bash on:srv1
type -a report
echo FULL-PATH > /root/answers/report-path
```

### What happened

```text
report is /usr/local/bin/report
report is /usr/bin/report
report is /bin/report
```

`type -a` walks `PATH` in order and lists every hit; the first is the one that runs, so the answer is `/usr/local/bin/report`. `/bin/report` is the same file as `/usr/bin/report`, seen again through the `/bin` link (lab `shell-files-tree`). Step through the search bash made:

```show
title: "bash walks PATH for report"
text: "Step through the search for the word report, one PATH directory at a time, left to right."
simplifies: "Functions and builtins are checked first and have no report; the hash table is empty because report has not run yet."
scene:
  type: lanes
  from: "shell-environment-variables, bash 5.2 on pyite/linux (echo $PATH, type -a report)"
  lanes: [{report: report}]
  slots: [{lsbin: /usr/local/sbin}, {lbin: /usr/local/bin}, {usbin: /usr/sbin}, {ubin: /usr/bin}, {sbin: /sbin}, {bin: /bin}]
simulate:
  - caption: "echo $PATH prints /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin. bash splits it at the colons and starts with the first directory."
    pins: {now: lsbin}
    mark: {report.lsbin: {text: "no report", tone: muted}}
  - caption: "/usr/local/bin has an executable file called report. The search stops here, so typing report runs the old 1.0."
    pins: {now: lbin}
    mark: {report.lbin: {text: "report 1.0: runs", tone: bad}}
  - caption: "The directories after it are never looked at. The packaged report 2.0 in /usr/bin is shadowed: hidden by the earlier match."
    pins: {now: null}
    mark: {report.usbin: {text: "not checked", tone: muted}, report.ubin: {text: "not checked", tone: muted}, report.sbin: {text: "not checked", tone: muted}, report.bin: {text: "not checked", tone: muted}}
  - caption: "type -a report walks the whole PATH and lists every hit: /usr/local/bin/report, /usr/bin/report and /bin/report. The first is the one that runs; /bin/report is /usr/bin/report again, through the /bin link."
    mark: {report.usbin: {text: "no report", tone: muted}, report.ubin: {text: "2.0: hidden (shadowed)", tone: warn}, report.sbin: {text: "no report", tone: muted}, report.bin: {text: "same file as /usr/bin", tone: info}}
```

Whenever a command behaves like an older version, `type -a` is the first thing to run: it shows shadowing at a glance.

```quiz
question: "`PATH` is `/usr/local/bin:/usr/bin`, and both directories hold an executable called backup. You type backup. Which runs?"
choices:
  - text: "/usr/local/bin/backup, because its directory comes first"
    correct: true
    why: "bash takes the first match while walking `PATH` from left to right."
  - text: "/usr/bin/backup, because packaged programs take priority"
    why: "bash knows nothing about packages; only the order of `PATH` counts."
  - text: "bash asks which one you mean"
    why: "It never asks; type -a is how you see that there are two."
```

## Part 3 — The shell's memory: hash

### The idea

Searching six directories for every command would be wasted work, so bash remembers. The first time it finds a command on `PATH`, it stores the full path in its **hash table**, a small lookup list inside the shell. Later runs use that path without searching.

The memory belongs to one shell, and bash trusts it. By default it doesn't check whether the file is still there (that check is the `checkhash` option, off by default).

### See it

You ran `report` in Part 2, so your shell has remembered it. `hash` on its own prints the table, and `type` says where the name points:

```bash on:srv1
hash
type report
```

```text
hits	command
   1	/usr/local/bin/report
report is hashed (/usr/local/bin/report)
```

The table has two columns: `hits` counts how often each command was used, and `command` is the remembered path. Your list also shows the other commands you ran. Commands in a pipeline, such as `grep` in `env | grep`, run in child shells and are remembered there, not here.

**Predict.** You move `/usr/local/bin/report` away and type `report` in the same terminal. Will bash find `/usr/bin/report`?

**Task 3.** Take the stale copy off the `PATH` (keep it in `/root` in case someone asks for it), run `report`, make the shell forget what it remembered, and save the output of the right version into `/root/answers/report-out`. The commands, in order:

- `mv` moves the old file to `/root/report-1.0.old`;
- `report` and `type report` show what the shell does now;
- `hash -r` empties the hash table;
- the last two lines run `report` again into the answer file, and show the file.

```bash on:srv1
mv /usr/local/bin/report /root/report-1.0.old
report
type report
hash -r
report > /root/answers/report-out
cat /root/answers/report-out
```

### What happened

```text
bash: /usr/local/bin/report: No such file or directory
report is hashed (/usr/local/bin/report)
report 2.0: 3 servers, all backed up
```

The first `report` failed although a good one exists in `/usr/bin`. bash ran its remembered path, and the error names that path, not the word you typed. `type` still says `hashed (/usr/local/bin/report)`. `hash -r` cleared the table, and the next search found `/usr/bin/report`.

```show
title: "A remembered path that is no longer there"
text: "Step through moving the old report away while the shell still remembers it."
simplifies: "Only the lines about report are kept; your hash table also lists the other commands you ran."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-environment-variables, bash 5.2 on pyite/linux (README output)"}
simulate:
  - caption: "report ran in Part 2, so the shell remembered where it found it. hash prints that list of remembered paths (the hash table): one hit, the path in /usr/local/bin."
    run:
      cmd: hash
      out: |
        hits	command
           1	/usr/local/bin/report
      hl: {"/usr/local/bin/report": info}
  - caption: "The old copy is moved out of the PATH. Only /usr/bin/report is left."
    run: {cmd: "mv /usr/local/bin/report /root/report-1.0.old", out: ""}
  - caption: "bash runs the remembered path without searching PATH, and the file isn't there. The error names that path, not the word you typed."
    run:
      cmd: report
      out: "bash: /usr/local/bin/report: No such file or directory"
      hl: {"No such file or directory": bad}
  - caption: "type still says the name is hashed to the old path. bash trusts its memory: the checkhash option is off by default."
    run:
      cmd: type report
      out: "report is hashed (/usr/local/bin/report)"
      hl: {"hashed (/usr/local/bin/report)": warn}
  - caption: "hash -r empties the list. The next report starts a fresh search, finds /usr/bin/report and remembers that instead."
    run: {cmd: hash -r, out: ""}
  - caption: "report runs the packaged 2.0, and its line is what Task 3 saves."
    run:
      cmd: "report > /root/answers/report-out; cat /root/answers/report-out"
      out: "report 2.0: 3 servers, all backed up"
      hl: {"report 2.0": ok}
```

A new terminal would have worked at once, since each shell starts with an empty table. `hash -d report` forgets only one name.

The opposite also happens. Say you install a new `report` into a directory earlier in `PATH`. A shell that already remembered `/usr/bin/report` keeps running the old one until `hash -r`.

```quiz
question: "After an upgrade moves a program from /usr/local/bin to /usr/bin, one terminal says No such file or directory and another runs it fine. Why?"
choices:
  - text: "The failing shell remembered the old path in its hash table; the other never ran it before, or started after the move"
    correct: true
    why: "Each shell has its own hash table, filled by its own searches; hash -r or a new shell fixes it."
  - text: "The two terminals have different `PATH` values"
    why: "Possible in general, but the error names the old full path, which is the hash table's signature."
  - text: "The file system is still copying the file"
    why: "A move inside one file system is a single rename; the new path works at once."
```

## Verify

```console
labctl check shell-environment-variables
```

The **Checks** panel runs the same checks.

## Security lens

- Whoever can write to a directory early in `PATH` decides what your commands run: a fake `ls` or `sudo` in `/usr/local/bin` would run instead of the real one. Keep every `PATH` directory owned by root and not writable by others (`ls -ld $(echo $PATH | tr : ' ')`).
- Never put `.` (the current directory) or an empty entry in root's `PATH`. Then typing `ls` inside a user's folder could run a file that user left there. Notice that bash's own fallback, used only when `PATH` isn't set at all, ends in `.`: `env -i bash -c 'echo $PATH'` on `srv1` prints `/usr/local/bin:/usr/local/sbin:/usr/bin:/usr/sbin:/bin:/sbin:.`.
- A process's environment can be read by root and by its own user, and is inherited by every child, so a password in one leaks into every program you start. `tr '\0' '\n' < /proc/PID/environ` shows a running process's starting environment.
- Spot shadowing with `type -a NAME`, and use full paths (`/usr/bin/report`) in scripts that run as root.

## Further consideration

1. cron starts its jobs with `PATH=/usr/bin:/bin` (crontab(5)), much shorter than your terminal's. What would you expect to happen to a script that calls `report` with no path, and how would you make it robust?
2. Why might a distribution put `/usr/local/bin` first in `PATH`, given that it makes shadowing like this possible? What would you lose by putting it last?

## Reference

- [GNU Bash manual, "Command Search and Execution"](https://www.gnu.org/software/bash/manual/html_node/Command-Search-and-Execution.html): functions, builtins, the hash table and the `PATH` search, exit status 127 (Concepts, Parts 2 and 3)
- [GNU Bash manual, "Environment"](https://www.gnu.org/software/bash/manual/html_node/Environment.html): exported variables, and `NAME=value command` for one command (Part 1)
- [GNU Bash manual, "Bourne Shell Builtins"](https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html): `export`, `hash -r`, `hash -d`, `.` (Parts 1 and 3)
- [GNU Bash manual, "Bash Builtins"](https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html): `declare -p` and its `-x` flag, `type -a` (Parts 1 and 2)
- [GNU Bash manual, "The Shopt Builtin"](https://www.gnu.org/software/bash/manual/html_node/The-Shopt-Builtin.html): `checkhash`, off by default (Part 3)
- [environ(7)](https://man7.org/linux/man-pages/man7/environ.7.html): the environment as a list of strings, inherited by a child, and the usual variables (Concepts)
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): a new program receives its environment from the caller (Part 1 card)
- [env(1)](https://man7.org/linux/man-pages/man1/env.1.html) and [printenv(1)](https://man7.org/linux/man-pages/man1/printenv.1.html): printing and changing a command's environment (Concepts)
- [Filesystem Hierarchy Standard 3.0, `/usr/local`](https://refspecs.linuxfoundation.org/FHS_3.0/fhs/ch04s09.html): the place for software installed locally (Part 2)
- [crontab(5)](https://man7.org/linux/man-pages/man5/crontab.5.html): the `PATH` cron gives its jobs (Further consideration)
- [proc_pid_environ(5)](https://man7.org/linux/man-pages/man5/proc_pid_environ.5.html): a process's initial environment in `/proc` (Security lens)
