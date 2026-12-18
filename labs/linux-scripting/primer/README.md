# Why script, and how bash runs a script

## Before you start

- `basics-linux-scripting`: your first script, variables, a loop, and checking exit status.
- Module 25 (`shell-files-expansion`, `shell-text-streams`, `shell-environment-variables`): how bash
  rewrites a command line before running it, where output goes, and how `PATH` and exported
  variables work.

## The big picture

Typing commands by hand works while you are watching the screen. On a real server, tasks must run
the same way every time, even at three in the morning with nobody logged in. This module turns
your shell skills into scripts you can trust: scripts that check their input, stop on errors,
explain themselves, and run on a schedule.

This reading lesson comes first and has nothing to run. Nearly every confusing script bug comes
from one of four places:

1. **The first line**, which tells the Linux kernel which program should read the file.
2. **The new process**, which isolates a script's changes from your own shell.
3. **The exit status**, the number every command hands back to report success or failure.
4. **Missing double quotes**, which let bash slice a single value into several words.

The labs in this module run on `srv1`, a Debian 13 server running GNU's Not Unix (GNU) Bash 5.2.37.
The diagram below shows how the module builds from this primer.

```mermaid
flowchart TD
  P["shell-primer and module 25<br/>(done)"] --> B["bash-primer<br/>(this lesson)"]
  B --> S["bash-scripts<br/>conditions, input, functions,<br/>expansions, automation"]
  S --> G["bash-git<br/>keeping scripts in Git"]
  S --> T["bash-troubleshooting<br/>broken scripts to fix"]
```

## Why an administrator scripts

Think of a recipe card in a busy kitchen. A cook who knows a dish by heart makes it well on a good
day. A recipe card produces the same dish every day, for every cook. When something goes wrong, you
can read the card and find the broken step.

System administration works the same way. A task you type from memory changes slightly each time.
A task written in a script runs the same way every time. Three benefits follow:

* **Repeatable.** A script runs the same steps in the same order on the tenth server as on the
  first, at three in the morning as at noon. It never skips a step because you were tired.
* **Reviewable.** A script is a plain text file. A colleague can read it before anyone trusts it,
  and Git (lab `bash-git`) records every change with who made it and why. You cannot review what
  someone typed into a terminal last Tuesday.
* **Schedulable.** A background scheduler can start a script; it cannot read your memory. A
  `systemd` timer or `cron` runs it every night with nobody logged in. Its exit code tells the
  scheduler whether the job worked, which you will build in `bash-scripts-automation`.

The trade-off is that a script must work without you watching. At the keyboard, you see an error
and stop. A script keeps going unless it was written to notice failures. That is why this lesson
spends so much time on exit codes and quoting: they are how a script stays safe on its own.

```show
title: The same check, typed and scripted
text: An administrator's nightly disk check, first done by hand, then written down once and run by a timer.
simplifies: The review and the timer are each one step; Git, the systemd timer unit and logging in to srv1 are left out.
stage:
  nodes:
    admin: {at: [60, 60], icon: "👤", label: administrator}
    script: {at: [300, 60], icon: "📄", label: check-disk.sh}
    review: {at: [540, 60], icon: "🔍", label: a colleague reviews}
    timer: {at: [300, 230], icon: "⏱", label: systemd timer}
    srv1: {at: [540, 230], kind: server, label: srv1}
  links: [admin-script, script-review, script-timer, timer-srv1, admin-srv1]
tables:
  "how it was done":
    columns: [night, by, "same steps?"]
    rows: []
simulate:
  - caption: Night 1. The administrator logs in to srv1 and types the checks from memory. It works, but nothing records exactly what was done.
    send: [{from: admin, to: srv1, label: "typed by hand", color: "#e8590c"}]
    tables: {"how it was done": {set: [["1", administrator, "from memory"]]}}
  - caption: The steps are written down once, as a script file. Now they have a name and can be read.
    send: [{from: admin, to: script, label: "write it down", color: "#1c7ed6"}]
  - caption: A colleague reads the script before it is trusted, and spots a mistake while it is still only text.
    send: [{from: script, to: review, label: "read it", color: "#1c7ed6"}, {from: review, to: script, label: "fix line 3", color: "#2b8a3e", at: 0.8}]
  - caption: Night 2 and every night after, the timer starts the script on srv1 with nobody logged in. The steps are identical each time.
    send: [{path: [script, timer, srv1], label: "run at 02:00", color: "#2b8a3e"}]
    tables: {"how it was done": {set: [["2, 3, 4 …", systemd timer, "yes, the script's"]]}}
  - caption: The script's exit code tells the timer whether the check passed. A non-zero code is recorded as a failure someone can be told about.
    send: [{from: srv1, to: timer, label: "exit status 0", color: "#2b8a3e"}]
```

```quiz
question: "Why does a script that runs every night from a timer need more care about errors than the same commands typed by hand?"
choices:
  - text: "Nobody is watching it, so it must notice failures itself, through exit codes"
    correct: true
    why: "At the keyboard you see an error and stop. A script carries on to the next line unless it checks the exit status."
  - text: "Commands behave differently when a timer starts them"
    why: "The commands are the same programs; what is missing is a person reading the output."
  - text: "Timers only run scripts that exit with 0"
    why: "A timer starts the script whatever happened last time; it records the exit status afterwards."
```

## What happens when you type `./script`

A script is a plain text file. A processor cannot run text; it only runs binary machine code. So
something must recognize that the file is a script and hand it to a program that can read it. On
Linux, that is the kernel's job, and the clue sits on the very first line.

Suppose you run `./whoami.sh one two`. Here is what happens step by step:

1. **No `PATH` search.** Because the name contains a slash (`/`), bash does not search `PATH` (the
   list of folders where the shell looks for commands). It uses the path you gave it directly.
2. **A new process asks the kernel.** Bash creates a new process—a copy of itself. That copy asks
   the kernel to run the file using the **execve(2)** system call (a request from a program to the
   operating system kernel).
3. **Permission check.** The kernel checks whether you have execute permission on the file.
4. **The `#!` check.** Next, the kernel reads the file's first two bytes. If they are `#!`, the
   file is an **interpreter script**, and the rest of the line names the program (the
   **interpreter**) that should run it.
5. **The kernel rewrites the command.** The `execve(2)` manual describes the result as
   `"interpreter [optional-arg] path arg..."`. Instead of running the text file, the kernel starts
   the interpreter and passes any optional argument, then the script's path, then your arguments.

That first line is called the **shebang** (short for "hash" and "bang"). It can name any program,
not just bash. That is why the same `./name` pattern runs a bash script, an `awk` program, or a
Python script.

Linux exposes every running process's command line in a virtual file at `/proc/<pid>/cmdline`, where
PID is the Process Identifier. Words in that file are separated by null bytes (`\0`). A small script
called `whoami.sh` can read its own `/proc` file to show the exact command line the kernel built:

```text
#!/bin/bash
printf '%s\n' "my command line: $(tr '\0' ' ' < /proc/$$/cmdline)"
```

This script prints the command line that started its own process:

- `#!/bin/bash`: the shebang line telling the kernel to run `/bin/bash` as the interpreter.
- `printf '%s\n' "..."`: prints the quoted text (`%s`) followed by a newline (`\n`).
- `$( ... )`: command substitution, which runs the command inside and inserts its output into the text.
- `tr '\0' ' '`: replaces every null byte (`\0`) with a space (` `) so the words are readable.
- `< /proc/$$/cmdline`: feeds the process's `cmdline` file into `tr` as input; `$$` is bash's variable for the current process's PID.

Running `./whoami.sh` with two arguments (`one` and `two`) on `srv1` produces:

```text
$ ./whoami.sh one two
my command line: /bin/bash ./whoami.sh one two
```

The `$` is the shell prompt, not part of the command. You typed three words (`./whoami.sh`, `one`,
and `two`), and the output shows four: `/bin/bash ./whoami.sh one two`. The kernel put `/bin/bash`
in front.

An optional argument works the same way. If a file named `./shebang-echo.sh` has a single line of
`#!/bin/echo the kernel ran:`, running `./shebang-echo.sh one two` prints
`the kernel ran: ./shebang-echo.sh one two`. `/bin/echo` simply prints its arguments, so you see the
optional argument first, then the script's path, then your arguments—exactly as `execve(2)`
describes. When bash itself is the interpreter, it opens the script and skips the `#!` line as a
comment because it starts with `#`.

When this step fails, the error message is easy to misread (measured on `srv1`):

| What went wrong | Error message | Exit status |
|---|---|---|
| No execute permission (`chmod +x` forgotten—`chmod +x` adds execute permission to a file) | `./hello.sh: Permission denied` | 126 |
| The `#!` line names an interpreter that does not exist (such as `#!/bin/nosuchshell`) | `./bad.sh: cannot execute: required file not found` | 127 |
| The file was saved on Windows with Carriage Return Line Feed (CRLF) line endings, leaving an invisible carriage return after `#!/bin/bash` | `./crlf.sh: cannot execute: required file not found` | 127 |

The last two errors are the exact same failure. The kernel looked for the named interpreter and
could not find it, returning `ENOENT` (its error code for "no such file or directory"). The script
itself exists; the interpreter name on line 1 does not.

What if a file has execute permission but **no** `#!` line? The kernel refuses to run it as not in
executable format (`ENOEXEC`). By its manual, bash then "assumes it is a shell script" and starts
a new bash process to read it. Do not rely on that fallback: always write the `#!` line so the
file clearly states which interpreter it needs.

```show
title: ./whoami.sh one two, from bash to the interpreter
text: "Step through who asks whom. The kernel, not bash, reads the #! line."
simplifies: Starting the new process (fork) and replacing its program (execve) are drawn as separate arrows; loading /bin/bash's own machine code and its libraries is left out.
stage:
  nodes:
    bash: {at: [60, 60], icon: "🐚", label: your bash}
    child: {at: [60, 230], icon: "⚙", label: new process}
    kernel: {at: [300, 140], icon: "🧠", label: kernel}
    file: {at: [540, 60], icon: "📄", label: ./whoami.sh}
    interp: {at: [540, 230], icon: "🐚", label: /bin/bash running it}
  links: [bash-child, child-kernel, bash-kernel, kernel-file, kernel-interp]
tables:
  "the process's command line":
    columns: [step, argv]
    rows: []
simulate:
  - caption: You type ./whoami.sh one two. The name has a slash, so bash doesn't search PATH. It starts a new process, a copy of itself, and waits.
    send: [{from: bash, to: child, label: "new process", color: "#1c7ed6"}]
    ports: {bash:child: {text: waiting, tone: muted}}
  - caption: The new process asks the kernel to execute ./whoami.sh with the words it was given. This is the execve system call.
    send: [{from: child, to: kernel, label: "execve ./whoami.sh", color: "#1c7ed6"}]
    tables: {"the process's command line": {set: [[asked for, "./whoami.sh one two"]]}}
  - caption: "The kernel checks execute permission, then reads the start of the file. It begins with #!, so the rest of the line, /bin/bash, is the interpreter."
    send: [{from: kernel, to: file, label: "read #! line", color: "#e8590c"}]
    ports: {file:kernel: {text: "#!/bin/bash", tone: info}}
  - caption: The kernel runs /bin/bash instead, in the same process, with the script's path and then your arguments after it.
    send: [{from: kernel, to: interp, label: "/bin/bash + path", color: "#2b8a3e"}]
    tables: {"the process's command line": {set: [[really run, "/bin/bash ./whoami.sh one two"]]}}
  - caption: "The new bash opens ./whoami.sh, skips the #! line as a comment, and runs the other lines one by one."
    send: [{from: interp, to: kernel, label: "read the lines", color: "#1c7ed6"}]
  - caption: The script ends. Its exit status goes back to your bash, which stops waiting and stores it in $?.
    send: [{path: [interp, kernel, bash], label: "exit status 0", color: "#2b8a3e"}]
    ports: {bash:child: null}
```

```quiz
question: "A script copied from a Windows laptop fails with 'cannot execute: required file not found', but the file is right there. What's wrong?"
choices:
  - text: "Its #! line ends in an invisible carriage return, so the kernel looks for an interpreter called /bin/bash plus that character"
    correct: true
    why: "The missing file is the interpreter, not the script. Converting the line ends to plain line feeds fixes it."
  - text: "It has no execute permission"
    why: "That gives 'Permission denied' and exit status 126, not 'required file not found'."
  - text: "bash can't read files written on Windows"
    why: "bash crlf.sh runs it (each line still carries a stray carriage return: its echo printed hi plus one); the failure is the kernel not finding the interpreter."
```

## A script is a new process

Because the kernel runs a script in a **new process**, the script gets its own private copy of
process state: its own variables, its own working directory, and its own open files. It starts with
a copy of what your shell passed on, then goes its own way. When the script ends, that copy is
thrown away. Nothing flows back to your shell except the exit status.

Think of sending a colleague to the stockroom with a photocopy of your shopping list. They can
scribble on their copy, walk into another room, and change their mind. Your own list and your own
location do not change. All you get back is "done" or "could not finish."

This test script, `hello.sh`, reports its own process ID and its parent's ID, moves to `/tmp`, and
sets a variable:

```text
#!/bin/bash
echo "I am process $$, my parent is $PPID"
echo "argument zero is: $0"
cd /tmp
echo "inside the script I am in $(pwd)"
greeting=hi
```

Each line shows a piece of the child process's own state:

- `$$`: the script's own PID.
- `$PPID`: the Parent Process Identifier (PPID), which is the PID of the shell that started the script.
- `$0`: argument zero, the name or path used to call the script.
- `cd /tmp`: changes the script's own working directory to `/tmp`.
- `$(pwd)`: runs `pwd` (print working directory) and inserts the folder path into the `echo` output.
- `greeting=hi`: creates a variable named `greeting` inside the script's process.

Here is what happens when you run `./hello.sh` on `srv1` from an interactive shell (process 268) in
`/root/bp`, and then check your own working directory with `pwd`:

```text
$ ./hello.sh
I am process 271, my parent is 268
argument zero is: ./hello.sh
inside the script I am in /tmp
$ pwd
/root/bp
```

Read the output top to bottom:

- `I am process 271, my parent is 268`: the kernel started a new child process (271) whose parent is your shell (268).
- `argument zero is: ./hello.sh`: `$0` records the exact path you typed.
- `inside the script I am in /tmp`: `cd /tmp` really moved process 271 to `/tmp`.
- `$ pwd` prints `/root/bp`: as soon as process 271 finished, all of its state disappeared. Your shell is still in `/root/bp`, and `greeting` is still unset.

The bash manual states this directly: a command run in a separate environment "cannot affect the
shell's execution environment." That is why a script such as `goto-logs.sh` that runs `cd /var/log`
seems to do nothing once it exits.

Not even all of your shell's variables make it into the child process. Only **exported** variables
are copied down (`shell-environment-variables` introduced `export`, which marks a variable to be
passed to child processes). If your shell runs `plain=one` and `export exported=two`, a script that
prints both shows `plain=[] exported=[two]` (the brackets make the empty value easy to see). Even
then, the copy is one-way: if the script runs `exported=changed`, your shell still holds `two`
afterward.

```show
title: The script's copy, and what comes back
text: "Watch two tables, your shell's state and the script's. Only one value crosses back."
simplifies: Other parts of a process's state (open files, umask, traps) are copied the same way but not drawn; the kernel's part is left out.
stage:
  nodes:
    shell: {at: [60, 140], icon: "🐚", label: "your shell (268)"}
    script: {at: [460, 140], icon: "⚙", label: "./hello.sh (271)"}
  links: [{shell-script: a copy}]
tables:
  "your shell":
    columns: [item, value]
    rows:
      - [directory, /root/bp]
      - [greeting, (unset)]
      - [exported, two]
  "the script":
    columns: [item, value]
    rows: []
simulate:
  - caption: The script starts as a new process. It gets a copy of your shell's directory and of the exported variables only.
    send: [{from: shell, to: script, label: "copy of state", color: "#1c7ed6"}]
    tables: {"the script": {set: [[directory, /root/bp], [exported, two]]}}
  - caption: The script runs cd /tmp. Its own directory changes; yours doesn't.
    tables: {"the script": {set: [[directory, /tmp]]}}
  - caption: It sets greeting=hi and changes exported. Both changes are in its copy.
    tables: {"the script": {set: [[greeting, hi], [exported, changed]]}}
  - caption: The script ends. Its process and every change in it disappear. Only the exit status reaches your shell.
    send: [{from: script, to: shell, label: "exit status 0", color: "#2b8a3e"}]
    tables: {"the script": {del: [directory, greeting, exported]}}
  - caption: Your shell is still in /root/bp, greeting is still unset and exported is still two.
    ports: {shell:script: {text: unchanged, tone: ok}}
```

```quiz
question: "set-proxy.sh runs export http_proxy=http://10.0.0.1:3128. You run ./set-proxy.sh, then curl. Does curl use the proxy?"
choices:
  - text: "No: the export happened in the script's own process, which ended; your shell never got the variable"
    correct: true
    why: "A child can't change its parent's variables. Reading the file with source would set it in your shell."
  - text: "Yes, because export makes a variable visible everywhere"
    why: "export passes a variable down to processes started after it, from that process. It never goes up to the parent."
  - text: "Only if the script is run as root"
    why: "Root makes no difference here: it is a property of processes, not of permissions."
```

## `./script`, `bash script` and `source script`

There are three ways to run a file of shell commands. They differ in the two exact things you just
met: whether the kernel reads the `#!` line, and whether a new process is created.

| | `./hello.sh` | `bash hello.sh` | `source hello.sh` (or `. hello.sh`) |
|---|---|---|---|
| Who runs the lines | the interpreter named on the `#!` line | the bash you named | your own shell |
| New process | yes | yes | **no** |
| Needs execute permission | yes | no (only read permission) | no (only read permission) |
| `#!` line | used by the kernel | ignored as a comment | ignored as a comment |
| Can change your directory and variables | no | no | **yes** |

Here is how those differences look when you run `hello.sh` on `srv1` from a shell (process 268) in
`/root/bp`:

* Running `bash hello.sh` starts a new child process (measured as process 273, parent 268, with
  `$0` set to `hello.sh`). Your shell stays in `/root/bp`.
* Running `source hello.sh` starts no new process at all. It prints `I am process 268`—your own
  shell's PID—and afterward `pwd` reports `/tmp` and `greeting` holds `hi`.

In bash, `source` and `.` are two names for the same **builtin** (a command built directly into
bash rather than a separate program on disk). The bash manual defines it as: "Read and execute
commands from filename in the current shell environment."

Which method should you choose?

* **Use `./script` for a standalone tool.** The file declares its own interpreter and runs safely
  in an isolated process.
* **Use `bash script` when you want to pick the interpreter or add an option**, such as
  `bash -x script` (`-x` turns on bash's trace mode so it prints every line as it runs; you use
  this in `bash-troubleshooting`).
* **Use `source` only for files meant to change your current shell**, such as `~/.bashrc`
  (`shell-environment-startup-files`) or a shared library of variables and functions. Sourcing an
  ordinary tool is risky: if the script runs `exit`, it closes your shell, and if it runs `cd`, it
  moves you too.

```show
title: Three ways to run hello.sh
text: The same file, run three ways, from a shell in /root/bp. Watch where the lines run.
simplifies: "The kernel's #! step is drawn as one arrow; the processes' numbers are the ones measured on srv1."
stage:
  nodes:
    shell: {at: [60, 140], icon: "🐚", label: "your shell (268)"}
    kernel: {at: [300, 50], icon: "🧠", label: kernel}
    p1: {at: [540, 50], icon: "⚙", label: "./hello.sh (271)"}
    p2: {at: [540, 230], icon: "⚙", label: "bash hello.sh (273)"}
    file: {at: [300, 230], icon: "📄", label: hello.sh}
  links: [shell-kernel, kernel-p1, shell-p2, shell-file, p2-file]
tables:
  "after each run":
    columns: [way, ran in, your directory]
    rows: []
simulate:
  - caption: "./hello.sh. The kernel checks execute permission, reads #!/bin/bash and starts /bin/bash with the path. The script runs in process 271."
    send: [{path: [shell, kernel, p1], label: "execve + #!", color: "#1c7ed6"}]
    tables: {"after each run": {set: [["./hello.sh", "271 (new)", /root/bp]]}}
  - caption: "bash hello.sh. Your shell starts the program bash, found in PATH, with hello.sh as its argument. That bash opens the file and reads it; the #! line is only a comment and execute permission isn't needed."
    send: [{from: shell, to: p2, label: "bash hello.sh", color: "#1c7ed6"}, {from: p2, to: file, label: read, color: "#e8590c", at: 0.7}]
    tables: {"after each run": {set: [["bash hello.sh", "273 (new)", /root/bp]]}}
  - caption: source hello.sh. No new process at all. Your own shell reads the lines and runs them as if you had typed them.
    send: [{from: shell, to: file, label: "read lines", color: "#c2255c"}]
    ports: {shell:file: {text: same process, tone: warn}}
  - caption: The script's cd /tmp ran in your shell, so you are now in /tmp, and greeting is set to hi.
    tables: {"after each run": {set: [["source hello.sh", "268 (yours)", /tmp]]}}
```

```quiz
question: "hello.sh has no execute permission. Which of the three ways still runs it?"
choices:
  - text: "bash hello.sh and source hello.sh, because both only read the file"
    correct: true
    why: "Execute permission is checked by the kernel's execve on the script; the other two open it as a file to read."
  - text: "Only ./hello.sh, because it is the proper way"
    why: "./hello.sh is the one that needs execute permission: without it, bash prints Permission denied and $? is 126."
  - text: "None of them: a file needs execute permission to be a script"
    why: "A script is only text. bash can read any file it may read, whatever its x bit."
```

## Exit codes: the language of success

When any process finishes, it hands the kernel a small number called its **exit status** (or exit
code), and the parent process collects it. The bash manual explains that exit statuses "fall
between 0 and 255," with one simple rule: "An exit status of zero indicates success. A non-zero
exit status indicates failure." There is one way to succeed and many ways to fail, so numbers 1
through 255 describe different kinds of failure. Bash stores the most recent exit status in `$?`.

This often surprises newcomers who expect `1` to mean true. In a shell, **0 means true**. Control
structures (`if` and `while`) and chaining operators (`&&` and `||`) test only this number. They
never read what a command printed to the screen.

| Status | Meaning | Examples (measured on `srv1`) |
|---|---|---|
| 0 | Success | `grep -q root /etc/passwd` → 0 (found a match) |
| 1 | General failure (each program documents its own meaning) | `grep -q zzzz /etc/passwd` → 1 (no match); `false` → 1 (`false` always fails) |
| 2 | Incorrect usage: a bad option or missing argument ("All builtins return an exit status of 2 to indicate incorrect usage") | `cd -Z` → 2 (`-Z` is not a valid option); `grep -q x /nonexist` → 2 (`grep` uses 2 for errors such as a missing file) |
| 126 | Command found, but could not be executed | `./hello.sh` without `chmod +x` → 126 |
| 127 | Command not found (or missing `#!` interpreter) | `nosuchcmd` → 127 (command not in `PATH`), or a bad shebang path |
| 128+n | Terminated by signal number *n* | Killed by `SIGTERM` (terminate signal, 15) → 143; killed by `SIGINT` (interrupt signal, 2, sent by Ctrl-C) → 130 |

In the `grep` examples above, `grep` searches a file for matching text and `-q` (quiet) tells it to
print nothing and report the result only through its exit status. You use `grep -q` in
`bash-scripts-conditions`.

Two extra rules matter when you write scripts:

* **Exit statuses wrap at 256.** The number is stored in eight bits (0–255), so `exit 300` wraps
  around to 44 (300 − 256).
* **The last command sets the script's status.** Unless a script calls `exit n` to set its exit
  status explicitly, its exit status is whatever its final command returned. A script that finishes
  with an `echo` reports 0 (success) even if every step before it failed. Lab
  `bash-scripts-functions-errors` shows how to catch those failures.

The operators `&&` and `||` let you chain short decisions from exit statuses alone. `a && b` runs
`b` only if `a` returned 0 (succeeded). `a || b` runs `b` only if `a` returned non-zero (failed).
For example, `grep -q root /etc/passwd && echo found || echo missing` prints `found` on `srv1`:
`grep -q` finds `root` in `/etc/passwd` and exits 0, so `&&` runs `echo found` and `||` skips
`echo missing`.

Be careful not to treat `a && b || c` as a full `if`/`else`. In `true && false || echo ...`, the
`echo` still runs even though `true` succeeded (exited 0). Because `true` succeeded, `&&` runs
`false`, which exits 1; `||` then sees that 1 from `false` and runs `echo`. The `||` operator
always reacts to the immediately preceding exit status, not to the original test.

```show
title: grep -q root /etc/passwd && echo found || echo missing
text: Each operator looks only at the exit status of what came just before it. Run twice, with a name that is there and one that isn't.
simplifies: The kernel's part in starting each command is left out; echo is really a bash builtin, drawn as a separate box.
stage:
  nodes:
    shell: {at: [60, 140], icon: "🐚", label: bash}
    grep: {at: [320, 30], icon: "⚙", label: grep -q}
    found: {at: [320, 140], icon: "✅", label: echo found}
    missing: {at: [320, 250], icon: "❌", label: echo missing}
  links: [shell-grep, shell-found, shell-missing]
tables:
  "$?":
    columns: [after, status]
    rows: []
simulate:
  - caption: First run. grep searches /etc/passwd for root, finds it, prints nothing (that's -q) and exits 0.
    send: [{from: shell, to: grep, label: "grep -q root", color: "#1c7ed6"}, {from: grep, to: shell, label: "0", color: "#2b8a3e", at: 0.8}]
    tables: {"$?": {set: [[grep, "0"]]}}
  - caption: The status is 0, so && runs echo found. It succeeds too, status 0.
    send: [{from: shell, to: found, label: "&& → run", color: "#2b8a3e"}]
    tables: {"$?": {set: [["echo found", "0"]]}}
  - caption: "|| sees 0 from echo found, so it skips echo missing."
    send: [{from: shell, to: missing, label: "|| → skip", color: "#868e96", drop: "status was 0"}]
  - caption: Second run with zzzz. grep finds no match and exits 1.
    send: [{from: shell, to: grep, label: "grep -q zzzz", color: "#1c7ed6"}, {from: grep, to: shell, label: "1", color: "#c92a2a", at: 0.8}]
    tables: {"$?": {set: [[grep, "1"]], del: ["echo found"]}}
  - caption: "&& sees 1 and skips echo found. || sees the same 1 and runs echo missing."
    send: [{from: shell, to: found, label: "&& → skip", color: "#868e96", drop: "status was 1"}, {from: shell, to: missing, label: "|| → run", color: "#c92a2a", at: 0.8}]
    tables: {"$?": {set: [["echo missing", "0"]]}}
```

```quiz
question: "A nightly job ends with status 127. What is the most likely cause?"
choices:
  - text: "A command in it wasn't found, for example because the timer's PATH lacks a folder your login shell has"
    correct: true
    why: "127 is bash's 'command not found' (or a missing #! interpreter). A job started by a timer has the PATH it was given, not the one your login shell built."
  - text: "The job was killed with Ctrl-C"
    why: "Death by a signal is 128 plus the signal's number: SIGINT gives 130."
  - text: "The script has no execute permission"
    why: "That's 126: the file was found but couldn't be executed."
```

## Quoting and word splitting: where most script bugs start

In `shell-files-expansion`, you saw that bash rewrites a command line before running it. One step
of that rewrite, **word splitting**, breaks more scripts than anything else.

Here is the plain idea. When you leave a variable or command result unquoted, bash replaces it with
its value and then slices that value apart at every space, tab, and newline. A single file name
with a space in it turns into two separate arguments. Worse, if any resulting piece contains a
wildcard character (`*`, `?`, or `[`), bash expands it against matching files in the current folder
(**pathname expansion**, also called globbing).

Formally, the bash manual says: "The shell scans the results of parameter expansion, command
substitution, and arithmetic expansion that did not occur within double quotes for word splitting."

In plain words: when an unquoted `$variable` or `$(command)` is replaced by its value, bash cuts that
value at spaces, tabs and newlines into several words. Then each word may be expanded again as a file
pattern if it holds `*`, `?` or `[`.

You rarely notice this at an interactive prompt because test file names seldom contain spaces. Real
scripts meet real file names, and real names have spaces.

Here is the bug in action. `count.sh` is meant to count the lines in the file passed as its first
argument:

```text
#!/bin/bash
file=$1
wc -l $file
```

- `file=$1`: saves the script's first argument (`$1`) in a variable named `file`.
- `wc -l $file`: runs `wc` (word count) with `-l` (count lines only) on the unquoted `$file`.

Now watch what happens on `srv1` when you run `count.sh` on a 3-line file named `Q4 report.txt`,
even though you carefully quoted `"Q4 report.txt"` at the prompt:

```text
$ ./count.sh "Q4 report.txt"
wc: Q4: No such file or directory
wc: report.txt: No such file or directory
0 total
$ echo $?
1
```

Reading the output:

- `wc` printed two "No such file or directory" errors—one for `Q4` and one for `report.txt`—because it received two file names instead of one.
- `0 total` is the combined line count of the two files it could not open.
- `$ echo $?` prints the exit status of `./count.sh`, which is `1` (failure).

Running the script with `bash -x` turns on bash's trace mode: it prints each command *after*
expansion, with a `+` in front, so you can see the exact words each command receives (you run
`bash -x` in `bash-troubleshooting`):

```text
$ bash -x ./count.sh "Q4 report.txt"
+ file='Q4 report.txt'
+ wc -l Q4 report.txt
```

The two trace lines pinpoint the bug:

1. **`+ file='Q4 report.txt'` worked.** Because you quoted the argument at the prompt, `$1` arrived
   as one word. Assigning it to `file` kept it intact, because bash never word-splits the text after
   `=` in a variable assignment.
2. **`+ wc -l Q4 report.txt` broke.** Because `$file` was unquoted, bash split `Q4 report.txt` at
   the space into two arguments: `Q4` and `report.txt`.

Changing line 3 to `wc -l "$file"` fixes the bug. Inside double quotes, bash skips word splitting
and pathname expansion. Now `wc` receives one argument (`+ wc -l 'Q4 report.txt'` under `bash -x`),
prints `3 Q4 report.txt`, and exits with status 0.

**ShellCheck**—a static analysis tool installed on `srv1`—reads a script without running it and
catches this mistake automatically (you run `shellcheck` in `bash-scripts-automation` and
`bash-troubleshooting`). On the unquoted `count.sh`, ShellCheck printed
`SC2086 (info): Double quote to prevent globbing and word splitting.`, pointed at `$file`, and
suggested `wc -l "$file"`. On the fixed script, it printed nothing and exited 0.

One short rule prevents most quoting bugs: **double-quote every expansion** (`"$var"` and
`"$(cmd)"`) unless you deliberately want bash to split it.

```show
title: wc -l $file, with file='Q4 report.txt'
text: Step through the unquoted line, then the quoted one, and watch the words wc receives.
simplifies: Only word splitting is shown; the other expansions have nothing to do on this line, and the kernel's part in starting wc is left out.
stage:
  nodes:
    you: {at: [60, 60], icon: "👤", label: you run count.sh}
    bash: {at: [60, 230], icon: "🐚", label: bash reading count.sh}
    wc: {at: [340, 230], icon: "⚙", label: wc -l}
    file: {at: [560, 230], icon: "📄", label: Q4 report.txt}
  links: [you-bash, bash-wc, wc-file]
tables:
  "words wc gets":
    columns: ["#", word]
    rows: []
simulate:
  - caption: You quoted the name, so the script's $1 is one word, Q4 report.txt. file=$1 copies it whole; an assignment is not split.
    send: [{from: you, to: bash, label: "$1 = one word", color: "#1c7ed6"}]
  - caption: wc -l $file. $file is replaced by Q4 report.txt, and because it was unquoted, bash splits it at the space.
    tables: {"words wc gets": {set: [["1", "-l"], ["2", Q4], ["3", report.txt]]}}
  - caption: wc tries to open a file called Q4 and one called report.txt. Neither exists. It prints two errors and 0 total, and exits 1.
    send: [{from: wc, to: file, label: "open Q4", color: "#c92a2a", drop: "no such file"}]
    ports: {wc:bash: {text: exit 1, tone: bad}}
  - caption: The fixed line, wc -l "$file". Inside double quotes the value is not split, so it stays one word.
    ports: {wc:bash: null}
    tables: {"words wc gets": {set: [["2", "Q4 report.txt"]], del: ["3"]}}
  - caption: wc opens the one file, counts 3 lines, prints 3 Q4 report.txt and exits 0.
    send: [{from: wc, to: file, label: "open it", color: "#2b8a3e"}]
    ports: {wc:bash: {text: exit 0, tone: ok}}
```

```quiz
question: "A backup script does dir=$(cat /etc/backup-dir) and then tar -czf /backup/b.tgz $dir. It works for months, then fails the day the folder is renamed to 'shared docs'. Why?"
choices:
  - text: "$dir is unquoted, so its value is split at the space and tar gets two names that don't exist"
    correct: true
    why: "Unquoted expansions are word-split. tar \"$dir\" would keep it one argument."
  - text: "$(cat ...) can't read a line with a space in it"
    why: "The command substitution reads it fine; and in an assignment the result isn't split. The split happens where $dir is used unquoted."
  - text: "tar doesn't accept folder names with spaces"
    why: "tar takes any name it is given as one argument. The name arrived as two."
```

## This module's labs, and the certifications

All labs in this module run on the same two hosts as module 25: `srv1` (`192.168.1.10`), the Debian
13 server, and `ws1` (`192.168.1.20`), a workstation on the same local area network (LAN).

| Lab | What you will build |
|---|---|
| `bash-scripts-conditions` | Branching and tests (`test`, `[[ ]]`, `if`, and `case`) driven by exit statuses |
| `bash-scripts-input-loops` | Reading script arguments (`$1`, `"$@"`, `shift`), option parsing with `getopts`, and reading a file line by line with `while read`, where quoting matters most |
| `bash-scripts-functions-errors` | Reusable functions, `local` variables, strict error handling with `set -euo pipefail`, and cleanup with `trap`, so a script notices failure |
| `bash-scripts-expansions` | Parameter expansion, command substitution, and arrays |
| `bash-scripts-automation` | A server check script scheduled by a `systemd` timer |
| `bash-git` | Keeping scripts in Git: initializing a repository (`git init`), committing, inspecting history and diffs, branching, and cloning from `ws1` over Secure Shell (SSH) |
| `bash-troubleshooting` | Fixing broken scripts with hidden faults using bash trace mode and ShellCheck |

```show
title: One check script, grown lab by lab
text: The bash-scripts series builds a server check step by step; each lab adds one ability.
simplifies: One box per lab; each lab's exact script and tasks are in the lab itself.
stage:
  nodes:
    cond: {at: [60, 60], icon: "❓", label: conditions}
    input: {at: [300, 60], icon: "📥", label: input and loops}
    func: {at: [540, 60], icon: "🧩", label: functions and errors}
    exp: {at: [540, 230], icon: "🔤", label: expansions}
    auto: {at: [300, 230], icon: "⏱", label: automation}
    git: {at: [60, 230], icon: "🗂", label: bash-git}
  links: [cond-input, input-func, func-exp, exp-auto, auto-git]
simulate:
  - caption: The script decides. It tests a file or a number and takes one branch or another with if and case.
    ports: {cond:input: {text: decides, tone: info}}
  - caption: It takes input. Arguments, options and the lines of a file drive a loop instead of values written into the script.
    send: [{from: cond, to: input, label: "+ input", color: "#1c7ed6"}]
  - caption: It is organised and careful. Functions name each job, and the script stops and cleans up when something fails.
    send: [{from: input, to: func, label: "+ functions", color: "#1c7ed6"}]
  - caption: It handles text well. Parameter expansion, command substitution and arrays replace fragile pipelines.
    send: [{from: func, to: exp, label: "+ expansions", color: "#1c7ed6"}]
  - caption: It runs by itself. A systemd timer starts it on a schedule and records its exit status.
    send: [{from: exp, to: auto, label: "+ schedule", color: "#2b8a3e"}]
  - caption: Finally it is kept in Git, so every change is recorded and can be reviewed.
    send: [{from: auto, to: git, label: "+ history", color: "#2b8a3e"}]
```

Three certifications cover these skills. PYITE maps only the topics; it has no exam content. The
objectives were read on 15 December 2026.

| Certification | Objectives this module covers |
|---|---|
| Linux Professional Institute (LPI) LPIC-1, exam 102-500, objectives version 5.0 | **105.2 Customize or write simple scripts**: standard sh syntax (loops, tests), command substitution, testing return values, chained commands, choosing the interpreter "through the shebang (#!) line", and the location, ownership and execution of scripts. **105.1 Customize and use the shell environment**: its "Write Bash functions" and `.`/`source` items here; the rest was module 25 |
| Red Hat Certified System Administrator (RHCSA), EX200, on Red Hat Enterprise Linux (RHEL) 10 | **Create simple shell scripts**: conditional code ("if, test, [], etc."), loops over files and command-line input, script inputs (`$1`, `$2`), and processing the output of commands within a script |
| Linux Foundation Certified System Administrator (LFCS) | "Essential Commands" (20% of the exam) lists "Basic Git Operations", which `bash-git` covers. Its published domains don't name scripting; the module's scripts are the tool you'd use for its service and troubleshooting tasks |

| Objective | Where in this module |
|---|---|
| LPIC-1 105.2: shebang, execution, return values, chaining | this lesson, `bash-scripts-conditions`, `bash-scripts-functions-errors` |
| LPIC-1 105.2: loops, tests, command substitution | `bash-scripts-conditions`, `bash-scripts-input-loops`, `bash-scripts-expansions` |
| LPIC-1 105.1: Bash functions, `source` | this lesson, `bash-scripts-functions-errors` |
| RHCSA: Create simple shell scripts | `bash-scripts-conditions`, `bash-scripts-input-loops`, `bash-scripts-expansions` |
| LFCS: Basic Git Operations | `bash-git` |

LPIC-1 105.2 also lists "conditional mailing to the superuser" and set-user-ID permissions on
scripts (a permission bit that runs a program as its file owner instead of the caller). The labs
have no mail server, and Linux ignores the set-user-ID bit on interpreter scripts (see `execve(2)`),
so this module does not practise either.

## Check your understanding

1. You run `./deploy.sh` and get `Permission denied`; your colleague runs `bash deploy.sh` and it
   works. Why the difference?

   <details class="deeper"><summary>Answer</summary>

   `./deploy.sh` asks the kernel to execute the file, and the kernel requires execute permission
   (exit status 126 without it). `bash deploy.sh` executes `bash`, which only opens the file to
   read it, so the file's execute permission bit does not matter.

   </details>

2. A script ends with `cd /srv/app`. After running it with `./`, you are still in
   your home folder. Is the script broken? How would you get the effect you wanted?

   <details class="deeper"><summary>Answer</summary>

   It is not broken. The script ran in its own process and changed that process's directory, which
   ended when the script finished. Running it with `source script` (or `. script`) executes the lines
   inside your own shell, so the `cd` sticks.

   </details>

3. What do exit statuses 0, 127, and 130 each tell you about the command that just ran?

   <details class="deeper"><summary>Answer</summary>

   0 means it succeeded. 127 means bash could not find the command (or the interpreter named on its
   `#!` line). 130 means it was killed by signal 2, `SIGINT`, which is what Ctrl-C sends (128 + 2).

   </details>

4. A script runs `rm $old`, expecting to remove one file named `/tmp/old *.log`. What could happen instead, and what is the fix?

   <details class="deeper"><summary>Answer</summary>

   Unquoted, the value splits at the space into `/tmp/old` and `*.log`. Bash then expands `*.log`
   to every `.log` file in the current directory, so the command could delete files you never
   meant to touch. `rm "$old"` passes exactly one file name.

   </details>

5. What does the kernel actually run when you invoke `./check.sh` with the argument `-v`, and the
   file starts with `#!/bin/bash`?

   <details class="deeper"><summary>Answer</summary>

   `/bin/bash ./check.sh -v`: the interpreter from the `#!` line first, then the script's path,
   then your arguments.

   </details>

## Where you'll see this

- `basics-linux-scripting`: your first script, `$?`, `&&`, and `||` (01-basics, done).
- `shell-files-expansion`, `shell-environment-variables`, `shell-environment-startup-files`: quoting, `export`, and sourced startup files (module 25, done).
- `bash-scripts-conditions`: conditional tests and branching, all driven by exit statuses.
- `bash-scripts-input-loops`: script arguments, option parsing, and reading files in loops, where quoting matters most.
- `bash-scripts-functions-errors`: functions, local variables, strict error handling, and cleanup traps so a script notices failure.
- `bash-scripts-expansions`: parameter expansion, command substitution, and arrays.
- `bash-scripts-automation`: a check script run by a `systemd` timer, reporting through its exit status.
- `bash-git`: keeping scripts in Git so changes can be reviewed.
- `bash-troubleshooting`: broken scripts to fix with bash trace mode and ShellCheck.

## Reference

- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): interpreter scripts, the `#!interpreter [optional-arg]` line and the "interpreter [optional-arg] path arg..." call; `ENOENT` for a missing interpreter, `EACCES` without execute permission, `ENOEXEC`; set-user-ID ignored on interpreter scripts on Linux (what happens on `./script`, certifications).
- [bash(1), as installed on srv1 (GNU Bash 5.2)](https://man7.org/linux/man-pages/man1/bash.1.html): COMMAND EXECUTION (a name with a slash, the separate execution environment, a file not in executable format run as a shell script, the `#!` line), COMMAND EXECUTION ENVIRONMENT ("cannot affect the shell's execution environment", what a child inherits), EXIT STATUS (0 to 255, zero is success, 127, 126, 128+N, builtins' 2, `$?`), SHELL BUILTIN COMMANDS (`source`/`.`, `exit`), SIMPLE COMMAND EXPANSION (what happens to the text after `=` in an assignment), Word Splitting and Pathname Expansion (quoting).
- [GNU Bash manual](https://www.gnu.org/software/bash/manual/bash.html): §3.7.2 Command Search and Execution, §3.7.3 Command Execution Environment, §3.7.5 Exit Status, §3.5.7 Word Splitting, §3.2.4 Lists of Commands (`&&` and `||`), §4.1 Bourne Shell Builtins (`.`, `source`), the same text as bash(1).
- [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html): `/proc/[pid]/cmdline`, used to show the command line the kernel built (what happens on `./script`).
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): the numbers of `SIGINT` (2) and `SIGTERM` (15) (exit codes).
- [grep(1)](https://man7.org/linux/man-pages/man1/grep.1.html): exit status 0 for a match, 1 for none, 2 for an error (exit codes).
- [ShellCheck wiki, SC2086](https://www.shellcheck.net/wiki/SC2086): "Double quote to prevent globbing and word splitting", as printed by ShellCheck 0.10.0 on srv1 (quoting).
- [systemd.timer(5)](https://man7.org/linux/man-pages/man5/systemd.timer.5.html): timers that start a service, and so a script, on a schedule (why script).
- [LPIC-1 objectives, version 5.0](https://www.lpi.org/our-certifications/exam-101-objectives/): exam 102 objectives 105.1 and 105.2 and their key knowledge areas (certifications).
- [Red Hat EX200 RHCSA exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam): RHEL 10, "Create simple shell scripts" and its four items (certifications).
- [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the domains and weights, "Essential Commands" and "Basic Git Operations" (certifications).
