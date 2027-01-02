# Why script, and how bash runs a script

## Introduction

**What a script is, and the problem it solves.** Typing commands by hand works while you are watching the screen. On a real server, tasks must run
the same way every time, even at three in the morning with nobody logged in. This module turns
your shell skills into scripts you can trust: scripts that check their input, stop on errors,
explain themselves, and run on a schedule.

**Where it came from.** The first Unix shell, by Ken Thompson at Bell Laboratories, was a command
interpreter and nothing more. You could put commands in a file, but the shell had no variables, no
functions and no flow control.

When people needed decisions, two separate programs were written: one called if, and one called
goto. The goto program read through the script to find a label, then moved the shell's reading
position to that line, so the shell carried on from there. In the mid-1970s John Mashey, also at
Bell Laboratories, built both into his version of the shell and added variables ([Korn, ksh
paper](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a)).

**Why Bourne's shell became the ancestor.** By the late 1970s Mashey's shell and Bourne's both had
large followings inside Bell Laboratories, and scripts for one did not run on the other. The two men
argued their cases at three successive Unix user group meetings, and a committee then chose Bourne's
as the standard.

David Korn, who tells the story, also names a contribution he says is often overlooked. Earlier
shells read the script itself from standard input, so a script couldn't sit in the middle of a
pipeline and read data. In Bourne's shell it can, which is why the wg script later in this lesson can be
used like any other command ([Korn, ksh
paper](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a)).

Bourne's own 1978 paper, and the idea that a file of commands runs like a program, is told step by
step in "Where shell scripts came from", under "Why an administrator scripts".

**Why bash exists.** Bash was created in 1989 by Brian Fox, supported by the Free Software
Foundation, for the GNU's Not Unix (GNU) Project, as a completely free alternative to the Bourne shell and other
proprietary shells ([Wikipedia, Bash](https://en.wikipedia.org/wiki/Bash_(Unix_shell))). Fox was an
employee of the Foundation, and the name is a pun on Stephen Bourne's ([Ramey, "The Bourne-Again
Shell"](https://aosabook.org/en/v1/bash.html)).

**Where it's used today.** Debian uses Bash as the default interactive shell for normal user
accounts. Most system scripts start with `#!/bin/sh` instead, and since the Squeeze release Debian
points `/bin/sh` at Dash, the Debian Almquist shell, a smaller and faster shell ([Debian Wiki,
Shell](https://wiki.debian.org/Shell)). At Google, Bash is the only shell scripting language
permitted for executables, and shell is kept for small utilities and simple wrapper scripts ([Google
Shell Style Guide](https://google.github.io/styleguide/shellguide.html)).

**Where this lesson fits.** This reading lesson comes first and has nothing to run. Nearly every confusing script bug comes
from one of four places:

1. **The first line**, which tells the Linux kernel which program should read the file.
2. **The new process**, which isolates a script's changes from your own shell.
3. **The exit status**, the number every command hands back to report success or failure.
4. **Missing double quotes**, which let bash slice a single value into several words.

The labs in this module run on `srv1`, a Debian 13 server running GNU Bash 5.2.37.
The diagram below shows how the module builds from this primer.

```mermaid
flowchart TD
  P["shell-primer and module 25<br/>(done)"] --> B["bash-primer<br/>(this lesson)"]
  B --> S["bash-scripts<br/>conditions, input, functions,<br/>expansions, automation"]
  S --> G["bash-git<br/>keeping scripts in Git"]
  S --> T["bash-troubleshooting<br/>broken scripts to fix"]
```

## Before you start

- `basics-linux-scripting`: your first script, variables, a loop, and checking exit status.
- Module 25, the shell module (`shell-files-expansion`, `shell-text-streams`, `shell-environment-variables`): how bash
  rewrites a command line before running it, where output goes, and how `PATH` and exported
  variables work.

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
  `systemd` timer or `cron` runs it every night with nobody logged in. Its exit status (explained below) tells the
  scheduler whether the job worked, which you will build in `bash-scripts-automation`.

The trade-off is that a script must work without you watching. At the keyboard, you see an error and
stop. A script keeps going unless it was written to notice failures. That is why this lesson spends
so much time on exit statuses and quoting: they are how a script stays safe on its own.

**When a script is the wrong tool.** The shell is good at starting other programs and joining them
together, and weak at handling data. Google's published shell style guide draws a line that many
teams borrow: a script that is mostly calling other utilities is fine in shell, but one over 100
lines, or with complicated control flow, should be rewritten in a more structured language, and
early, because scripts grow ([Google Shell Style
Guide](https://google.github.io/styleguide/shellguide.html)).

The number is one company's rule, not a law. The reading lesson on Python later in this module picks
up where that line falls.

### Where shell scripts came from

Scripts weren't always this capable. In the earlier Unix shells, the notation for control flow
(if this, then that; repeat this) was weaker, and it wasn't part of the shell itself. In July
1978, S. R. Bourne described a new Unix shell in the Bell System Technical Journal.
He wrote that it was both a command language and a programming language, and that it differed
from its predecessors in having more powerful control flow, understood by the shell itself.

Bourne's decision was to **give the shell real programming constructs (`if`, `while`, `for`, `case`,
variables and parameters), and to let a file of commands run exactly like a program**. A command's
return code, today's exit status, could steer the flow of control. His paper's own example is a file
`wg` holding `who | grep $1`: once the file is marked executable, typing `wg fred` runs it like any
other command. Bash, the shell on `srv1`, is the GNU Project's "Bourne Again SHell", and every
script in this module works on that idea.

**What bash inherited.** Bash was written as a free alternative to Bourne's shell (the Introduction
tells the story). The cost of being a faithful successor is that bash also inherited the old
shell's odd corners. The rest of this lesson is largely about two of them: exit statuses that count
upward from success, and unquoted values that fall apart at spaces.

```show
title: "A file of commands becomes a program"
text: "Step through the example in Bourne's 1978 paper: from a command typed by hand to a script you run by name."
simplifies: "The paper's own wg example; the output of who and the paper's other constructs are left out."
stage:
  nodes:
    you: {at: [40, 130], kind: host, label: you at the keyboard}
    sh: {at: [280, 130], kind: server, label: the shell}
    wg: {at: [520, 130], icon: "📄", label: "file wg: who | grep $1"}
  links: [you-sh, sh-wg]
tables:
  "the wg example":
    columns: [step, you type, the shell runs]
    rows: []
simulate:
  - caption: "To see whether fred is logged in, you type a pipeline by hand: who lists the users, grep keeps fred's line."
    send: [{from: you, to: sh, label: who | grep fred}]
    ports: {sh:you: {text: typed by hand, tone: info}}
    tables: {"the wg example": {set: [["1", who | grep fred, the pipeline you typed]]}}
  - caption: "Put the pipeline in a file named wg, with $1 standing for the first argument. sh wg fred reads the file and runs it with fred as $1 (Bourne, BSTJ 1978, section III)."
    send:
      - {from: you, to: sh, label: sh wg fred}
      - {from: wg, to: sh, label: who | grep $1, at: 0.8}
    ports: {sh:you: null, sh:wg: {text: $1 is fred, tone: ok}}
    tables: {"the wg example": {set: [["2", sh wg fred, who | grep fred]]}}
  - caption: "Mark wg executable, and wg fred does the same. In Bourne's words, shell procedures and programs can be used interchangeably."
    send:
      - {from: you, to: sh, label: wg fred}
      - {from: wg, to: sh, label: who | grep $1, at: 0.8}
    ports: {wg:sh: {text: executable, tone: ok}, sh:you: {text: like a program, tone: ok}}
    tables: {"the wg example": {set: [["3", wg fred, who | grep fred]]}}
  - caption: "In the end that is how every script in this module runs: by name, like a program, with arguments in $1, $2 and on, and an exit status that steers the flow."
    send:
      - {from: you, to: sh, label: ./check-disk.sh}
      - {from: sh, to: you, label: exit status, color: "#2b8a3e", at: 0.8}
    ports: {sh:wg: null, wg:sh: null}
    tables: {"the wg example": {set: [["4", ./check-disk.sh, "the script, as a program"]]}}
```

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

**Why the kernel reads the line.** Before the shebang existed, only the shell knew how to run a
script. The kernel refused a text file, and the shell noticed and read the file itself. That worked
until some other program tried to start your script, or until the script was written for a different
interpreter. Once the kernel handles the line, a script can be started by any program, process
listings show its real name, and other interpreters fit in more smoothly ([Ritchie's mail, quoted by
Mascheck](https://www.in-ulm.de/~mascheck/various/shebang/4.0BSD_newsys_sys1.c.html)).

**What it costs.** The kernel does very little with the line. It wants a complete path, because it
does no searching ([Mascheck, "The #! magic"](https://www.in-ulm.de/~mascheck/various/shebang/)). So
a script names the place where its interpreter lives, and it breaks on a machine that keeps the
interpreter somewhere else.

<details class="deeper"><summary>Going deeper: where the shebang came from</summary>

In a mail dated 10 January 1980, Dennis Ritchie announced that the
kernel would handle the interpreter line ([Ritchie's mail, quoted by
Mascheck](https://www.in-ulm.de/~mascheck/various/shebang/4.0BSD_newsys_sys1.c.html)). That first
version allowed the line only 16 characters ([Mascheck, "The #!
magic"](https://www.in-ulm.de/~mascheck/various/shebang/)). In 2009 Ritchie wrote that the idea was
not his own: he thought he had picked it up from someone at a Berkeley Unix conference ([Wikipedia,
Shebang](https://en.wikipedia.org/wiki/Shebang_(Unix))).

</details>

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
simplifies: "Starting the new process (fork) and the execve call are drawn as one message from your bash; loading /bin/bash's own machine code and its libraries is left out. The kernel's rewritten command line is the one whoami.sh read from /proc."
scene:
  type: ladder
  from: "throwaway run, srv1 of bash-scripts-input-loops (pyite/linux, bash 5.2.37)"
  parties: [{bash: "your bash (PID 264)"}, {kernel: kernel}, {interp: interpreter}]
simulate:
  - caption: "You type ./whoami.sh one two. The name has a slash, so bash doesn't search PATH. It starts a new process and asks the kernel to run the file: the execve system call, with the three words you typed."
    send:
      - from: bash
        to: kernel
        label: "execve ./whoami.sh"
        pdu: {proto: execve(2), path: ./whoami.sh, argv: [./whoami.sh, one, two]}
  - caption: "The kernel checks execute permission, then reads the file's first bytes. od -c shows them: # ! / b i n / b a s h. The file is an interpreter script."
    mark: {kernel: "reads #!/bin/bash"}
  - caption: "The kernel runs /bin/bash instead, in the same process, with the script's path and then your arguments after it: four words where you typed three."
    send:
      - from: kernel
        to: interp
        label: "/bin/bash ./whoami.sh one two"
        pdu: {proto: argv (from /proc/PID/cmdline), argv: [/bin/bash, ./whoami.sh, one, two]}
        new: [argv]
  - caption: "The new bash opens ./whoami.sh, skips the #! line as a comment, and runs the printf, which reads its own /proc file and prints my command line: /bin/bash ./whoami.sh one two."
    mark: {interp: "prints argv"}
  - caption: "The script ends. Its exit status goes back to your bash, which stores it in $?: exit 0."
    send: [{from: interp, to: bash, label: "exit status 0"}]
  - caption: "The #! line can name any program, with one optional argument. For #!/bin/echo the kernel ran:, the kernel starts /bin/echo, which prints what it was given: the kernel ran: ./shebang-echo.sh one two."
    send:
      - from: bash
        to: kernel
        label: "execve ./shebang-echo.sh"
      - from: kernel
        to: interp
        label: "/bin/echo + 'the kernel ran:' + path"
        at: 0.8
        pdu: {proto: argv, interpreter: /bin/echo, optional arg: "the kernel ran:", path: ./shebang-echo.sh, args: [one, two]}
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

**Why the wall is there.** Bourne's 1978 paper states the rule as a property of Unix itself: a
process may not change its caller's surroundings unless the caller asks for it ([Bourne
1978](https://archive.org/details/bstj57-6-1971)).

The gain is safety. You can run a stranger's script without wondering what it did to your current
folder, your variables or your shell options. The price is that a script can't hand back a changed
setting, even when you want one. Whatever it has to say must go through its output, a file, or its
exit status, which this lesson comes to shortly.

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

**Why cd can't be a separate program.** The same wall explains why some commands are built into the
shell. If cd were an ordinary program, it would start as a child process, change its own folder, and
exit, leaving you where you were. Chet Ramey, who wrote a chapter on how bash is built, says
builtins mostly exist to keep or change the shell's own internal state, and gives cd as the classic
example ([Ramey, "The Bourne-Again Shell"](https://aosabook.org/en/v1/bash.html)).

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
text: "The same file, run three ways, from a shell (PID 264) in /root/bp. Watch which process runs the lines."
simplifies: "Only the processes involved are drawn. The run used a non-interactive bash, so source printed argument zero bash and parent 0; in your terminal they differ."
scene:
  type: tree
  from: "throwaway run, srv1 of bash-scripts-input-loops (pyite/linux, bash 5.2.37)"
  nodes:
    - {id: sh, label: "your shell, PID 264"}
    - {id: p283, parent: sh, label: "./hello.sh, PID 283", hidden: true}
    - {id: p285, parent: sh, label: "bash hello.sh, PID 285", hidden: true}
start: {mark: {sh: {text: "in /root/bp", tone: info}}}
simulate:
  - caption: "./hello.sh. The kernel reads #!/bin/bash and starts /bin/bash in a new process: I am process 283, my parent is 264. It moves itself to /tmp."
    add: [p283]
    mark: {p283: {text: "$0 ./hello.sh, in /tmp", tone: warn}}
  - caption: "The script ends and process 283 is gone, with its directory. pwd in your shell still prints /root/bp."
    del: [p283]
    mark: {sh: {text: "pwd: /root/bp", tone: ok}}
  - caption: "bash hello.sh. Your shell starts the program bash with hello.sh as its argument: process 285, parent 264, $0 hello.sh. The #! line is only a comment here."
    add: [p285]
    mark: {p285: {text: "$0 hello.sh, in /tmp", tone: warn}}
  - caption: "It ends the same way, and your shell is still in /root/bp."
    del: [p285]
    mark: {sh: {text: "pwd: /root/bp", tone: ok}}
  - caption: "source hello.sh. No new process: I am process 264, your own shell. Its cd /tmp and greeting=hi happen to you: pwd now prints /tmp."
    mark: {sh: {text: "pwd: /tmp, greeting=hi", tone: bad}}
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

**Why zero means success.** Bourne's paper already describes it as a convention: by custom, a
command returns zero when it works and something else when it fails ([Bourne
1978](https://archive.org/details/bstj57-6-1971)). The paper doesn't say why it was that way round.
This lesson's own reading is the practical one: success needs no explanation, so one value is
enough, while failure needs many, so it gets the rest.

**Why 126 and 127 are special.** A program that can't be found and a program that can't be started
are different problems with different fixes. Without fixed numbers, a script could tell them apart
only by reading the error text, and that text changes with the language the system is set to. The
Rationale of the Portable Operating System Interface (POSIX), the standard that describes what a
Unix shell must do, gives that as the reason for the two numbers ([POSIX Rationale,
C.2.8.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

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

<details class="deeper"><summary>Going deeper: two ways an exit status can mislead</summary>

**A count can turn into success.** Suppose a script finds 256 bad files and passes that count to
exit. The status wraps to 0, and the caller hears "all good". The POSIX Rationale warns against
using a count, or any calculated value, as an exit status for exactly this reason. It calls the
wrapping unfortunate, but required because existing systems have always behaved that way ([POSIX
Rationale, C.2.8.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).
Report the count as text, and keep the status for the kind of result.

**128 plus a signal is a hint, not proof.** Nothing stops a program from calling exit with 143
itself. The Rationale describes 128 plus the signal number as what shells have historically
returned, and admits the overlap: a command may also exit with a number in that range ([POSIX
Rationale, C.2.8.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). So
143 almost always means "ended by the terminate signal", but the log is what confirms it.

</details>

The operators `&&` and `||` let you chain short decisions from exit statuses alone. `a && b` runs
`b` only if `a` returned 0 (succeeded). `a || b` runs `b` only if `a` returned non-zero (failed).
For example, `grep -q root /etc/passwd && echo found || echo missing` prints `found` on `srv1`:
`grep -q` finds `root` in `/etc/passwd` and exits 0, so `&&` runs `echo found` and `||` skips
`echo missing`.

Be careful not to treat `a && b || c` as a full `if`/`else`. In `true && false || echo ...`, the
`echo` still runs even though `true` succeeded (exited 0). Because `true` succeeded, `&&` runs
`false`, which exits 1; `||` then sees that 1 from `false` and runs `echo`. The `||` operator
always reacts to the immediately preceding exit status, not to the original test.

**Why the two operators have equal rank.** In the C language, "and" binds tighter than "or", so
people who know C read these lines wrongly. The authors of the POSIX standard looked at doing it C's
way. They kept the shell's older equal ranking, because changing it would have broken existing
scripts in subtle ways ([POSIX Rationale,
C.2.9.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). When a line
needs both a "then" and an "otherwise", write a full if.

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

**Why would a shell do that?** Because it began as a place to type commands, not as a language for
handling data. Bourne wrote that such a language should be "free from superfluous characters", so
words you type usually need no quotes at all ([Bourne
1978](https://archive.org/details/bstj57-6-1971)). A programming language makes you put quotes
around text and leave names bare. The shell does the opposite: bare words are text. That makes
typing a command quick, and it makes a variable that holds a space quietly dangerous.

**What it is good for.** Splitting is what lets one variable hold several options and still reach
the command as separate words. Bash now has a safer tool for that job, the array, which you meet in
the expansions lab. Splitting used to be worse. Earlier shells split everything on the line, not
only the results of expansions, and the POSIX Rationale describes severe problems and security
trouble from it ([POSIX Rationale,
C.2.6.5](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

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
text: Step through count.sh run on a 3-line file named Q4 report.txt, with and without quotes around $file.
simplifies: Output as printed; the kernel's part in starting wc is left out.
scene: {type: terminal, host: "root@srv1: /root/bp", prompt: "#", from: "throwaway run, srv1 of bash-scripts-input-loops (pyite/linux, bash 5.2.37)"}
simulate:
  - caption: "You quoted the name, so the script's $1 is one word. But line 3, wc -l $file, is unquoted: wc gets two names, Q4 and report.txt, and opens neither."
    run:
      cmd: ./count.sh "Q4 report.txt"; echo "exit $?"
      out: |
        wc: Q4: No such file or directory
        wc: report.txt: No such file or directory
        0 total
        exit 1
      hl: {"wc: Q4:": bad, "wc: report.txt:": bad}
  - caption: "bash -x prints each command after expansion. The assignment kept the name whole; the wc line shows it split at the space."
    run:
      cmd: bash -x ./count.sh "Q4 report.txt"
      out: |
        + file='Q4 report.txt'
        + wc -l Q4 report.txt
        wc: Q4: No such file or directory
        wc: report.txt: No such file or directory
        0 total
      hl: {"+ file='Q4 report.txt'": ok, "+ wc -l Q4 report.txt": bad}
  - caption: "With line 3 changed to wc -l \"$file\", the trace shows one quoted word, and wc counts 3 lines."
    run:
      cmd: bash -x ./count.sh "Q4 report.txt"
      out: |
        + file='Q4 report.txt'
        + wc -l 'Q4 report.txt'
        3 Q4 report.txt
      hl: {"+ wc -l 'Q4 report.txt'": ok}
  - caption: "Run normally, the fixed script prints the count and exits 0."
    run:
      cmd: ./count.sh "Q4 report.txt"; echo "exit $?"
      out: |
        3 Q4 report.txt
        exit 0
      hl: {"exit 0": ok}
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
text: The module's labs build a server check step by step; each lab adds one ability, in course order.
simplifies: One item per lab, named after the lab's main tools; each lab's exact script and tasks are in the lab itself. bash-troubleshooting, which fixes broken scripts, isn't drawn.
scene:
  type: lanes
  from: "the module's lab list: labs/linux-scripting (module.yaml, scripts/series.yaml)"
  lanes: [{script: the check script}]
  slots: [{cond: conditions}, {input: input-loops}, {func: functions-errors}, {exp: expansions}, {auto: automation}, {git: "Git (bash-git)"}]
  items:
    - {id: i1, lane: script, at: cond, text: "test, [[ ]], if, case", hidden: true}
    - {id: i2, lane: script, at: input, text: "\"$@\", getopts, read", hidden: true}
    - {id: i3, lane: script, at: func, text: "local, set -e, trap", hidden: true}
    - {id: i4, lane: script, at: exp, text: "${var#}, $( ), arrays", hidden: true}
    - {id: i5, lane: script, at: auto, text: "systemd timer", hidden: true}
    - {id: i6, lane: script, at: git, text: "git commit, clone", hidden: true}
simulate:
  - caption: The script decides. It tests a file or a number and takes one branch or another with if and case, driven by exit statuses.
    pins: {now: cond}
    add: [i1]
  - caption: It takes input. Arguments, options and the lines of a file drive a loop instead of values written into the script.
    pins: {now: input}
    add: [i2]
  - caption: It is organized and careful. Functions name each job, and the script stops and cleans up when something fails.
    pins: {now: func}
    add: [i3]
  - caption: It handles text well. Parameter expansion, command substitution and arrays replace fragile pipelines.
    pins: {now: exp}
    add: [i4]
  - caption: It runs by itself. A systemd timer starts it on a schedule and records its exit status.
    pins: {now: auto}
    add: [i5]
  - caption: Finally it is kept in Git, so every change is recorded, can be reviewed, and is shared from srv1 to ws1 over SSH.
    pins: {now: git}
    add: [i6]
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
so this module does not practice either.

<details class="deeper"><summary>Going deeper: why Linux ignores set-user-ID on scripts</summary>

Letting a script run as its owner sounds handy, and it was one of the gains Ritchie listed for the
shebang in 1980 ([Ritchie's mail, quoted by
Mascheck](https://www.in-ulm.de/~mascheck/various/shebang/4.0BSD_newsys_sys1.c.html)). The trouble
is that two programs open the file, one after the other. The kernel opens it first, to read line 1
and the permission bit. Then the interpreter starts, with the owner's power, and opens the file
again by name. In the gap between the two, an attacker who controls that name can point it at a
different file, and the interpreter runs that file instead.

The Unix list of frequently asked questions (FAQ) describes this gap ([Unix FAQ
4.7](http://www.faqs.org/faqs/unix-faq/faq/part4/section-7.html)). Linux closes it by not honoring
the bit on scripts at all ([execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html)). To let
ordinary users run one privileged task, administrators use a tool built for that, such as sudo.

</details>

## Summary

- A script makes a task repeatable, reviewable and schedulable. The price is that it must notice failures itself, because nobody is watching.
- When you run a script by its path, the kernel reads the shebang line and starts the interpreter named there, followed by the script's path and your arguments.
- A script runs in a new process with a copy of your shell's state. Its changes to folders and variables end with it, and only the exit status comes back.
- Running a script by its path needs execute permission. Naming bash yourself needs only read permission. Sourcing a file runs its lines in your own shell, so its changes stay.
- Exit status 0 means success and every other number means failure. 126 is found but not executable, 127 is not found, and 128 plus n means ended by signal n.
- Without an explicit exit, a script's status is that of its last command, so a script that ends with an echo reports success even if earlier steps failed.
- The and-list and the or-list each react to the exit status just before them, so chaining both is not a full if and else.
- Bash splits an unquoted value at spaces, tabs and newlines, and then expands any wildcards in the pieces. Double-quote every expansion unless you want that.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Script | A plain text file of commands that an interpreter reads and runs | What happens when you type ./script |
| Shebang | The first line of a script, starting with #!, which names its interpreter | What happens when you type ./script |
| Interpreter | The program that reads a script and carries it out | What happens when you type ./script |
| execve | The system call that asks the kernel to run a file | What happens when you type ./script |
| Exported variable | A variable marked to be copied to child processes | A script is a new process |
| Builtin | A command built into bash, not a separate program on disk | ./script, bash script and source script |
| Sourcing | Reading a file's commands into the current shell, with no new process | ./script, bash script and source script |
| Exit status (exit code) | The number from 0 to 255 that a process hands back when it ends; 0 is success | Exit codes: the language of success |
| Word splitting | Bash cutting an unquoted value into words at spaces, tabs and newlines | Quoting and word splitting: where most script bugs start |
| Pathname expansion (globbing) | Bash replacing a wildcard pattern with the matching file names | Quoting and word splitting: where most script bugs start |
| Trace mode | A bash mode that prints each command after expansion, just before running it | Quoting and word splitting: where most script bugs start |
| ShellCheck | A tool that reads a script without running it and points out likely mistakes | Quoting and word splitting: where most script bugs start |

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

- S. R. Bourne, ["UNIX Time-Sharing System: The UNIX Shell"](https://archive.org/details/bstj57-6-1971), Bell System Technical Journal 57(6), July–August 1978, pp. 1971–1990: both a programming and a command language, control flow more powerful than its predecessors' and understood by the shell itself (Abstract, I. Introduction), the `wg` example and shell procedures used interchangeably with programs (III. Shell Procedures), return codes steering control flow (Abstract)
- [GNU Bash](https://www.gnu.org/software/bash/): the GNU Project's shell, the Bourne Again SHell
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
- [Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html): "When to use Shell": small utilities and wrappers, and the 100-line guideline (why script); "Bash is the only shell scripting language permitted for executables" and small utilities or simple wrapper scripts (Introduction)
- [David G. Korn, "ksh: An Extensible High Level Language"](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a): the history section: Thompson's shell, the separate if and goto programs, Mashey's shell, the choice of Bourne's as the standard, scripts inside pipelines (Introduction)
- [Wikipedia, Bash (Unix shell)](https://en.wikipedia.org/wiki/Bash_(Unix_shell)): Brian Fox, the Free Software Foundation's support, creation in 1989, a free alternative to the Bourne shell (Introduction)
- [Chet Ramey, "The Bourne-Again Shell", The Architecture of Open Source Applications, volume 1](https://aosabook.org/en/v1/bash.html): Brian Fox as a Foundation employee, the name; builtins that exist to change the shell's own state (Introduction, a script is a new process)
- [Sven Mascheck, "The #! magic, details about the shebang/hash-bang mechanism"](https://www.in-ulm.de/~mascheck/various/shebang/): the 16-character limit and Ritchie's remark that he got the idea elsewhere (what happens on ./script and its fold on the shebang's history, certifications)
- [Ritchie's mail of 10 January 1980, quoted by Mascheck](https://www.in-ulm.de/~mascheck/various/shebang/4.0BSD_newsys_sys1.c.html): the kernel now handles the interpreter line, and the gains he listed (what happens on ./script and its fold on the shebang's history, certifications)
- [execve(2), Linux manual page](https://man7.org/linux/man-pages/man2/execve.2.html): Linux ignores the set-user-ID bit on scripts (certifications)
- [Wikipedia, Shebang (Unix)](https://en.wikipedia.org/wiki/Shebang_(Unix)): Ritchie's 2009 account of where the idea came from (what happens on ./script, fold on the shebang's history)
- [POSIX.1-2024 Rationale, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): 126 and 127, the wrap at 256 and the 128 range (C.2.8.2), equal precedence of the two list operators (C.2.9.3), field splitting (C.2.6.5) (exit codes, quoting)
- [Debian Wiki, Shell](https://wiki.debian.org/Shell): Bash as the default interactive shell for normal user accounts, system scripts on `#!/bin/sh`, Dash as `/bin/sh` since Squeeze (Introduction)
- [Unix FAQ, question 4.7](http://www.faqs.org/faqs/unix-faq/faq/part4/section-7.html): why set-user-ID scripts are unsafe (certifications)
