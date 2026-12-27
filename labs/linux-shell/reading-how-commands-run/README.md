# What the shell does with a command line

## Before you start

Read `shell-primer` first. Its section "How bash reads a line" lists bash's steps and walks one `grep` line through them. This lesson keeps that list and goes underneath it: why each step exists, what the shell does between "find the command" and "run it", and how each step shows when it goes wrong.

It also helps to have met processes in `systemd-primer` (process 1, parents and children) and scripts in `bash-primer`. You type the commands shown here in the labs named next to them, or on your own Debian or Red Hat Enterprise Linux (RHEL) machine.

This is a reading, not a lab. Nothing here needs a network, so the lesson starts nothing. The three step-through cards are worked from the rules in the GNU Bash Reference Manual, version 5.3, and the Linux manual pages, not from a recorded run, and each card says so.

## The big picture

When you press Enter, bash does not just "run what you typed". It works through a fixed list of steps, and the GNU Bash Reference Manual (the bash manual, from here on) writes that list down in its section on shell operation. In short, the shell:

1. reads a line;
2. cuts it into words and operators, following the quoting rules, and replaces aliases;
3. groups those pieces into commands;
4. expands each word, in a fixed order;
5. sets up redirections and removes them from the word list;
6. runs the command;
7. usually waits for it and collects its exit status.

Every surprise you will meet at a prompt lives in one of those steps. "It printed a star", "it said command not found", "the file with a space vanished", "cd did nothing": each has one step to blame. The rest of this lesson takes the steps in order and, for each one, asks two questions. What does the manual say happens? And what would you see if it went wrong?

```mermaid
flowchart TD
  A["read a line"] --> B["words and operators<br/>(aliases replaced)"]
  B --> C["parse into commands"]
  C --> D["expand each word<br/>(fixed order)"]
  D --> E["find the command"]
  E --> F["fork a child, set up<br/>redirections, exec"]
  F --> G["wait, store $?"]
```

## Concepts for this lesson

- **Token**: one unit the shell reads, either a **word** (`ls`, `~/logs/*.log`) or an **operator** (`|`, `>`, `;`, `&&`).
- **Metacharacter**: a character that ends a word when it isn't quoted: space, tab, newline, and `| & ; ( ) < >`.
- **Expansion**: a rewrite of a word before the command runs, such as `~` becoming your home folder.
- **Builtin**: a command built into bash itself, such as `cd` or `type`, which runs without starting another program.
- **Process**: a running program, with its own memory, its own current folder and its own open files. A **child** is a process another one created.
- **Environment**: the list of `name=value` strings handed to a new program when it starts.
- **Exit status**: the number from 0 to 255 a command hands back; 0 means success.
- **Subshell**: a copy of the shell, running as a separate process.

## Reading the line: words, operators and quotes

**The plain idea.** Before bash can do anything clever, it has to know where one word ends and the next begins. It reads characters left to right and cuts at metacharacters. `ls -l /tmp>out` is four tokens, `ls`, `-l`, `/tmp` and `> out`'s two parts, because `>` ends a word even without a space around it.

A good picture is a clerk sorting a typed form. The clerk first separates the entries, then looks at what each entry says. The analogy stops at quotes: a quote is an instruction to the clerk about *how* to read, and it disappears from the form before anyone else sees it.

The bash manual has four ways to quote, and each turns off a different amount:

| Quoting | What it keeps literal | What still works inside |
|---|---|---|
| `\x` (backslash) | the one next character | nothing to switch off: it is one character |
| `'...'` (single quotes) | every character | nothing; a single quote can't appear inside, not even after a backslash |
| `"..."` (double quotes) | every character except `$`, `` ` `` and `\` (and `!` when history expansion is on) | variables, `$(...)`, `$((...))`; a backslash only before `$`, `` ` ``, `"`, `\` or a newline |
| `$'...'` (dollar-single quotes) | like single quotes | backslash escapes such as `\n` and `\t`, decoded the way the C language does |

The important line is double quotes. They stop word splitting and filename expansion, but they do *not* stop the expansions that start with `$`. That is exactly why `"$HOME"` is the safe way to write a variable: its value arrives, but nothing then cuts it up.

**Aliases are replaced here, while reading.** The manual says alias expansion happens in this tokenizing step. When the first word of a command is an unquoted word matching an alias, bash swaps in the alias's text and reads that text as if you had typed it. This early timing explains a rule that surprises people: an alias defined on a line takes effect from the *next* line, because the rest of the current line was already read.

```quiz
question: "You type alias ll='ls -l'; ll on one line, in a shell where no ll existed before. What happens to the ll after the semicolon?"
choices:
  - text: "bash doesn't run it as the alias: the whole line was read before the alias was defined, so ll is searched for as a command"
    correct: true
    why: "Aliases are replaced while the line is read. The manual says a definition takes effect from the next line read, not on its own line."
  - text: "It runs ls -l, because the alias is defined first, from left to right"
    why: "Running happens left to right, but reading, where aliases are replaced, happened for the whole line before anything ran."
  - text: "bash rejects the line as a syntax error"
    why: "The line is valid. Only the second ll isn't replaced, because it was read too early."
```

## The expansion order

**The plain idea.** After cutting the line into words, bash rewrites each word in a fixed order, like an assembly line where each station does one job. Your program receives only what comes off the end of the line. The order matters because a later station works on what an earlier one produced.

The bash manual lists the order like this:

1. **Brace expansion**: `file{1,2}` becomes `file1 file2`. The names need not exist.
2. **Tilde, parameter and variable, arithmetic, and command substitution**, done together, left to right through the word: `~` becomes a home folder, `$NAME` a value, `$((2+3))` a number, `$(cmd)` the command's output.
3. **Word splitting**: unquoted results of step 2 are cut wherever they contain a character from the `IFS` variable (by default space, tab and newline).
4. **Filename expansion** (globbing): an unquoted `*`, `?` or `[` makes the word a pattern, replaced by the sorted names that match.
5. **Quote removal**: the quote characters you typed are deleted.

Two facts from the manual prevent most confusion. First, only brace expansion, word splitting and filename expansion can turn one word into several; the others turn one word into one word. Second, word splitting only looks at the *results* of step 2 that were not inside double quotes. Words you typed are never split again.

```show
title: Two lines, station by station
text: "Watch ls ~/logs/*.log and echo \"$HOME\" $((2+3)) go through bash's expansions. Each row is one word as you typed it."
simplifies: "Worked by hand from the bash manual's rules, not a recorded run. HOME=/home/alice and the two files app.log and web.log in ~/logs are an example. Steps 1 and 2 of the manual's order are one column each; chips shorten paths with …."
scene:
  type: lanes
  from: "GNU Bash Reference Manual 5.3, 3.5 Shell Expansions (3.5.1 to 3.5.9), rules applied by hand"
  lanes: [{a1: "line A, word 1"}, {a2: "line A, word 2"}, {b1: "line B, word 1"}, {b2: "line B, word 2"}, {b3: "line B, word 3"}]
  slots: [{typed: "0 as typed"}, {brace: "1 braces"}, {lr: "2 ~ $ $(( )) $( )"}, {split: "3 word splitting"}, {glob: "4 filename expansion"}, {quote: "5 quote removal"}, {gets: "the command gets"}]
simulate:
  - caption: "bash has cut each line at its spaces. Line A has two words and line B has three. None of them contains braces, so station 1 changes nothing."
    pins: {now: brace}
    mark: {a1.typed: ls, a2.typed: "~/logs/*.log", b1.typed: echo, b2.typed: "\"$HOME\"", b3.typed: "$((2+3))", a2.brace: {text: no braces, tone: muted}}
  - caption: "Station 2, left to right. The ~ at the start of word A2 becomes HOME's value. \"$HOME\" becomes the value, with the quotes still there. $((2+3)) becomes 5."
    pins: {now: lr}
    mark: {a2.lr: "/home/alice/logs/*.log", b2.lr: "\"/home/alice\"", b3.lr: {text: "5", tone: info}}
  - caption: "Word splitting looks only at unquoted results of station 2. The 5 is unquoted but holds no space, so it stays one word. \"/home/alice\" is quoted, and the manual treats the result of a tilde as quoted too."
    pins: {now: split}
    mark: {b2.split: {text: "quoted: not split", tone: muted}, b3.split: {text: "no IFS character", tone: muted}, a2.split: {text: "~ result: not split", tone: muted}}
  - caption: "Filename expansion. Word A2 still has an unquoted *, which came from what you typed, not from the tilde. bash replaces the pattern with the matching names, sorted: two words now."
    pins: {now: glob}
    mark: {a2.glob: {text: "app.log + web.log", tone: info}, b2.glob: {text: "no * ? [", tone: muted}}
  - caption: "Quote removal deletes the two quote characters you typed around $HOME. Quotes that came out of an expansion would stay; there are none here."
    pins: {now: quote}
    mark: {b2.quote: {text: /home/alice, tone: ok}}
  - caption: "ls receives two arguments, …/logs/app.log and …/logs/web.log, and never sees a ~ or a *. echo receives /home/alice and 5, and prints them separated by one space."
    pins: {now: gets}
    mark: {a1.gets: ls, a2.gets: {text: "2 full paths", tone: ok}, b1.gets: echo, b2.gets: {text: /home/alice, tone: ok}, b3.gets: {text: "5", tone: ok}}
```

**Command substitution runs a whole command.** The manual says bash runs the command inside `$(...)` in a subshell and puts its standard output in place, with any trailing newlines deleted. So `$(date)` costs a new process, and an output with spaces is split at station 3 unless you write `"$(date)"`.

**A glob that matches nothing.** If no file matches, the manual says the word is left unchanged. The program then receives the literal pattern, with its star. Two shell options change this. `nullglob` removes the word, and `failglob` makes bash print an error and not run the command at all. Both are off by default.

<details class="deeper"><summary>Going deeper: where bash and POSIX differ</summary>

The Portable Operating System Interface (POSIX) standard, Issue 8 of 2024, defines the shell that `sh` scripts are written for. Its word expansions are the same list without brace expansion: tilde, parameter, command substitution and arithmetic from beginning to end, then field splitting (its name for word splitting), pathname expansion and quote removal. POSIX allows an "implementation-defined" expansion of words with braces and commas, applied before all the others. That is the slot bash's brace expansion fills, so a script that relies on `{a,b}` is a bash script, not a portable `sh` one.

The manual also lists process substitution, `<(cmd)`, which bash performs at the same time as station 2 on systems that support it. The `"$@"` parameter and arrays written as `"${name[@]}"` are the documented exceptions to "one word in, one word out" at station 2.

</details>

```quiz
question: "In a folder with no .txt files, a script runs ls *.txt. What happens, with bash's default options?"
choices:
  - text: "ls receives the word *.txt, star included, and reports that no such file exists"
    correct: true
    why: "A pattern that matches nothing is left unchanged unless nullglob or failglob is set, so the program gets the literal text."
  - text: "ls receives no arguments and lists the whole folder"
    why: "That is what nullglob does, and it's off by default."
  - text: "bash refuses to run ls and prints an error"
    why: "Only with failglob set. By default bash passes the pattern through."
```

## Finding the command

**The plain idea.** Once the words are final, the first one names the command. bash has several places a name can come from, and it checks them in a fixed order, stopping at the first match. It is like asking for "Sam" at a front desk: the receptionist checks the nickname list first, then the people in the building, and only then looks Sam up in the city directory. The analogy stops at one point: bash remembers where it found a program last time, and a real receptionist doesn't trust that memory blindly. bash, by default, does.

The search, from the manual's sections on aliases and on command search:

1. **Alias**: already replaced while reading the line (previous section).
2. **Function**: a named group of commands defined in this shell.
3. **Builtin**: a command inside bash.
4. **The hash table**: bash's memory of the full path where it last found each program.
5. **A `PATH` search**: each folder in `PATH`, in order, for an executable file with that name. A found path goes into the hash table.

If the name contains a slash, as in `./backup.sh` or `/usr/bin/ls`, bash skips the search entirely and runs that exact file. If the search fails, bash looks for a function called `command_not_found_handle`. Without one, bash prints an error and returns exit status 127.

**Why `cd` has to be a builtin.** The chdir(2) manual page says changing the folder changes it for the *calling process*, and a child created by fork inherits its parent's folder. If `cd` were a separate program, it would change its own folder, exit, and leave your shell exactly where it was. The bash manual puts it generally: builtins exist for things "impossible or inconvenient to obtain with separate utilities".

```show
title: "ls is an alias and a program: who wins?"
text: "Someone ran alias ls='ls -F'. Watch how bash resolves ls /tmp, and how a backslash skips the alias."
simplifies: "Worked from the bash manual's rules, not a recorded run. The alias is the manual's own example; /usr/bin/ls is where ls was in shell-environment-docs. Reserved words (if, time) are left out of the search."
scene:
  type: table
  from: "bash manual 5.3, 3.7.2 and 6.6 (alias ls='ls -F'); /usr/bin/ls as in shell-environment-docs"
tables:
  "how bash resolves ls":
    columns: [order, bash checks, result]
    rows:
      - ["1", "alias (while reading)", "?"]
      - ["2", "function", "?"]
      - ["3", "builtin", "?"]
      - ["4", "hash table", "?"]
      - ["5", "PATH folders, in order", "?"]
simulate:
  - caption: "You type ls /tmp. While reading the line, bash sees that the first word, ls, is an unquoted alias name, and swaps in the alias's text."
    tables: {"how bash resolves ls": {set: [["1", "alias (while reading)", "ls becomes ls -F"]]}}
    mark: {"how bash resolves ls": {"1": warn}}
  - caption: "The replacement starts with ls again. The manual says a word identical to the alias being expanded is not expanded a second time, so the line is now ls -F /tmp."
    mark: {"how bash resolves ls": {"1": info}}
  - caption: "No function and no builtin is called ls, so bash moves on to programs on disk."
    tables: {"how bash resolves ls": {set: [["2", "function", "none"], ["3", "builtin", "not a builtin"]]}}
    mark: {"how bash resolves ls": {"2": muted, "3": muted}}
  - caption: "First use in this shell: the hash table has no ls yet, so bash searches each PATH folder in order. The first executable file called ls is /usr/bin/ls. bash remembers it."
    tables: {"how bash resolves ls": {set: [["4", "hash table", "empty: search PATH"], ["5", "PATH folders, in order", "/usr/bin/ls, now remembered"]]}}
    mark: {"how bash resolves ls": {"5": ok}}
  - caption: "Now you type \\ls /tmp. The backslash quotes the word, and only unquoted words are checked for aliases, so no -F is added. The hash table answers at once."
    tables: {"how bash resolves ls": {set: [["1", "alias (while reading)", "skipped: \\ls is quoted"], ["4", "hash table", "hit: /usr/bin/ls"]]}}
    mark: {"how bash resolves ls": {"1": muted, "4": ok, "5": muted}}
  - caption: "The same program ran both times, once with -F added and once without. type -a ls would list the alias first and the file after it: that is how you spot an alias hiding a program."
    mark: {"how bash resolves ls": {"1": warn, "5": ok}}
```

**Asking the shell instead of guessing.** You run these in `shell-environment-docs` on `srv1`, or on any Linux machine with bash:

```text
type -a ls
command -v ls
```

- `type` is a builtin that says how each name "would be interpreted if used as a command name".
- `-a` lists every match, in the order bash would try them: aliases, reserved words, functions, builtins, then each file found in `PATH`. Without `-a`, `type` shows only the one that would run.
- `ls` is the name to look up. You may give several names.
- `command -v` prints a single word: the command name or the file path bash would use. It is the short answer a script can test, because it returns a non-zero status when the name isn't found.

**Looking at the hash table.** The same machine, the same shell:

```text
hash
hash -r
```

- `hash` with no arguments prints what bash remembers: for each program it has run, how many times the table was used (hits) and the full path.
- `hash -r` makes bash forget every remembered path. The manual adds that assigning anything to `PATH` clears the table too, so the next use of each name searches again.

`shell-environment-variables` shows the table filling up on a real run. The table belongs to one shell process, so a shell in a new terminal starts with its own, empty table, while the shell you've been using still trusts its old entries.

The output is one line per match for `type -a`. Read each line as "this name is a …", and the first line is the one that runs. `shell-environment-docs` shows real output and reads it line by line.

<details class="deeper"><summary>Going deeper: POSIX special builtins, and bypassing a function</summary>

POSIX names a small set of **special builtins**, such as `.`, `export`, `exec`, `set` and `unset`. In its command search, special builtins are found *before* functions. bash follows that only in POSIX mode; normally, a function can shadow any builtin. The manual also notes that, in POSIX mode, an assignment placed before a special builtin stays in effect after it.

To skip a function of the same name, write `command ls`: the `command` builtin runs only builtins or programs found through `PATH`. That is how a function called `ls` can call the real `ls` without calling itself forever.

</details>

```show
title: Asking bash what a name is
text: Step through type -a and command -v in a throwaway PYITE lab container, a Debian 13 host with bash and no aliases set.
simplifies: "A fresh root shell with no aliases or functions defined; only three names are asked about."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest bash -c '...', GNU bash on Debian 13"
simulate:
  - caption: "PATH lists six folders. bash searches them left to right for any name that isn't an alias, a function or a builtin."
    run:
      cmd: echo "$PATH"
      out: /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
      hl: {"/usr/local/sbin": info}
  - caption: "echo is a builtin, and also a program in two folders. The builtin wins, because builtins come before the PATH search."
    run:
      cmd: type -a echo
      out: |
        echo is a shell builtin
        echo is /usr/bin/echo
        echo is /bin/echo
      hl: {"echo is a shell builtin": ok}
  - caption: "ls is only a program. It shows up twice, once for each folder in PATH that holds it, and the first match in PATH order, /usr/bin/ls, is the one that runs."
    run:
      cmd: type -a ls; command -v ls
      out: |
        ls is /usr/bin/ls
        ls is /bin/ls
        /usr/bin/ls
      hl: {"/usr/bin/ls": ok}
  - caption: "cd is a builtin with no program at all: a program couldn't change the shell's own directory. So type answers with one line, and a lookup never reaches PATH."
    run:
      cmd: type -a cd
      out: cd is a shell builtin
      hl: {"cd is a shell builtin": ok}
```

```quiz
question: "You install a newer tool in /usr/local/bin, which comes before /usr/bin in PATH. The old copy in /usr/bin still runs in the terminal you had open. Why?"
choices:
  - text: "bash had remembered the old path in its hash table and no longer searches PATH for that name"
    correct: true
    why: "The manual says bash searches PATH only if the command isn't in the hash table. hash -r, or any assignment to PATH, makes it forget."
  - text: "PATH is read only when you log in"
    why: "PATH is read every time a search happens. Here no search happened, because the hash table answered."
  - text: "Programs in /usr/bin always win over /usr/local/bin"
    why: "The folders are tried in PATH's order. A fresh shell would find the new copy first."
```

## Running it: fork, exec and wait

**The plain idea.** For a program on disk, bash can't just "jump into" it; that would end bash. Instead it makes a copy of itself, and the copy turns into the program. `systemd-primer` explains the three system calls (requests a program makes to the kernel) in detail; here is what they mean for the shell.

1. **fork**: the fork(2) manual page says it creates a new process "by duplicating the calling process". The child gets its own process identifier (PID), and its copies of the parent's open files point at the same files.
2. **exec**: in the child, execve(2) replaces the running program with the new one. It "does not return on success". Open files stay open across it, unless they are marked close-on-exec.
3. **wait**: the parent waits. The manual says the exit status is "the value returned by the waitpid system call".

A sticky note is a fair picture of the environment. The copy carries the same notes the parent had, and exec keeps whatever notes it was handed. The picture stops at the return trip: nothing the child writes ever comes back to the parent, except one number, its exit status.

```mermaid
sequenceDiagram
  participant B as bash
  participant C as child
  participant K as kernel
  B->>K: fork
  K-->>C: copy of bash
  C->>C: redirections
  C->>K: execve /usr/bin/ls
  Note over C: now ls
  C-->>B: exit status
  Note over B: stores it in $?
```

**The words become the program's arguments.** execve takes an array of strings, `argv`, as the new program's command-line arguments. bash fills it with the words left after expansion; the manual says argument 0 "is set to the name given". So `ls ~/logs/*.log` hands `ls` the array `ls`, `/home/alice/logs/app.log`, `/home/alice/logs/web.log`. The program can't tell whether you typed a pattern, two paths or a variable: it only ever sees the finished words. Globbing is the shell's job, done before the program existed.

**What the child gets.** The manual lists the separate environment a program runs in. It gets the shell's open files plus the command's redirections, the current folder, the file creation mask, and the variables and functions marked for export. It cannot change any of these in the shell: the manual says such a command "cannot affect the shell's execution environment".

**Exported variables.** Not every shell variable reaches a program. The environment(7) page describes the environment as an array of `name=value` strings that execve hands to the new program. Only variables marked with `export` go into it. Writing `NAME=value command` puts a variable into that one command's environment and leaves the shell unchanged; `shell-environment-variables` shows the difference on a real script.

**The exit status.** Every command ends with a number from 0 to 255, which bash stores in `$?`. Zero means success; anything else is a kind of failure. The manual reserves some values:

| Status | Meaning |
|---|---|
| 0 | success |
| 1 to 125 | the command's own failure codes; grep(1), for example, returns 1 when no line matched and 2 on an error |
| 126 | the command was found but could not be executed |
| 127 | the command was not found |
| 128 + N | the command was killed by signal number N |

<details class="deeper"><summary>Going deeper: a file that isn't a program</summary>

If execve fails because the file isn't in an executable format, and it isn't a folder, the manual says bash assumes it is a shell script and runs it with a new bash. A script that starts with `#!` is handled by the kernel instead: execve reads the interpreter's path from that first line. The `exec` builtin skips the fork: `exec cmd` replaces the shell itself with `cmd`, so when `cmd` ends, that shell is gone.

</details>

```quiz
question: "A program you start changes its own current folder and sets a new variable, then exits. What changes in your shell?"
choices:
  - text: "Nothing except $?, which now holds the program's exit status"
    correct: true
    why: "The child had copies. Its folder and variables vanish with it; only the exit status comes back through wait."
  - text: "The variable appears in your shell, but the folder stays the same"
    why: "Variables travel only from parent to child, in the environment execve hands over, never back."
  - text: "Both change, because the child shares the shell's memory"
    why: "fork(2) says the two run in separate memory spaces; writes by one don't affect the other."
```

## Subshell or current shell

**The plain idea.** Some commands run inside your shell and can change it; others run in a copy and can't. Knowing which is which explains a whole family of "it did nothing" puzzles. The manual defines a **subshell** as "a copy of the shell process".

| You write | Where it runs | Can it change your shell? |
|---|---|---|
| `cd /tmp`, `export X=1` | builtins, in the current shell | yes |
| `./script.sh` or `bash script.sh` | a new bash, a child process | no |
| `source script.sh` or `. script.sh` | the current shell reads the file | yes |
| `( cd /tmp; ls )` | a subshell | no: you are back where you were after `)` |
| `$(cmd)` | a subshell | no |
| `a \| b` | each part in its own subshell | no |

**Why `cd` in a script doesn't move your terminal.** The manual's section on shell scripts says that running an executable script is equivalent to running `bash` with the file's name: bash "creates a new instance of itself". The `cd` inside works perfectly, in that new instance. When the script ends, the instance ends, and your terminal's shell was never touched. `bash-primer` shows this with a real script.

**Why `source` does.** The `.` builtin, also spelled `source`, "reads and executes commands from the filename argument in the current shell context". No new process starts, so a `cd`, a variable or a function in the file stays after it ends. That is how your `~/.bashrc` gets its aliases into your shell, as `shell-environment-startup-files` shows. The file doesn't even need to be executable.

The catch is in pipelines. The manual says builtins in a pipeline also run in a subshell, except possibly the last part when the `lastpipe` option is on and job control is off. So `echo hi | read x` sets `x` in a copy that ends at once.

```quiz
question: "A script called goproj does cd /srv/project. You type goproj, and your prompt still shows your home folder. What is the fix that keeps the cd?"
choices:
  - text: "Run it with source goproj, so the current shell reads the commands itself"
    correct: true
    why: "source runs the file in the current shell context, so the cd changes your shell's folder."
  - text: "Make the script executable with chmod +x"
    why: "It already ran. An executable script still runs in a new bash, whose folder ends with it."
  - text: "Add export before the cd"
    why: "export marks variables for children. A child's folder still never travels back to the parent."
```

## Redirections and pipelines

**The plain idea.** A redirection is rewiring done before the program starts. The program just writes to "standard output", file descriptor 1, and never knows that number now points at a file. A **pipe** is a one-way channel inside the kernel; a pipeline connects one program's output to the next one's input, and the programs run *at the same time*.

**Redirections are set up before exec.** The manual says the separate environment holds "the shell's open files, plus any modifications and additions specified by redirections to the command". The child opens and connects them, then calls execve, and execve(2) keeps them open. They are processed left to right, which is why order matters. The manual's own example: `ls > dirlist 2>&1` sends both output and errors to `dirlist`, while `ls 2>&1 > dirlist` sends only the output there, because standard error was copied from standard output *before* it moved. `shell-text-streams` takes this apart.

**A trap that follows from this.** The manual says `>` creates the file if it doesn't exist, and "if it does exist it is truncated to zero size". The truncation happens when the redirection is set up, before the program runs. So `sort names.txt > names.txt` empties `names.txt` first, and `sort` then reads an empty file. Write to a new file, and rename it afterwards.

**Pipes are connected first.** The manual says the pipe connection "is performed before any redirections specified by" the command, so a redirection on a pipeline's command overrides its pipe. Each command in a multi-command pipeline "is executed in its own subshell, which is a separate process". The shell waits for all of them to finish.

```show
title: "The processes behind grep error app.log | sort | uniq -c"
text: "One child per command, all started together, all children of your shell. In this example, app.log has no line containing error."
simplifies: "Worked from the bash manual and fork(2), not a recorded run; no PIDs shown. What sits between process 1 and your shell depends on how you logged in. sort and uniq are assumed to succeed."
scene:
  type: tree
  layout: outline
  from: "bash manual 5.3, 3.2.3 Pipelines and 3.7.3; fork(2); grep(1) EXIT STATUS"
  nodes:
    - {id: p1, label: "process 1 (systemd)"}
    - {id: login, parent: p1, label: "login chain (varies)"}
    - {id: bash, parent: login, label: "bash, your shell"}
    - {id: g, parent: bash, label: "grep error app.log", hidden: true}
    - {id: s, parent: bash, label: "sort", hidden: true}
    - {id: u, parent: bash, label: "uniq -c", hidden: true}
simulate:
  - caption: "bash reads the line and finds two | operators, so the pipeline has three commands. Your shell is a descendant of process 1, like every process."
    mark: {bash: {text: reading the line, tone: info}}
  - caption: "bash makes two pipes and forks three children, one per command. Each starts as a copy of bash, with its own PID and bash as its parent."
    add: [g, s, u]
    mark: {bash: {text: parent of 3, tone: info}, g: copy of bash, s: copy of bash, u: copy of bash}
  - caption: "Each child connects its pipe ends first, then its own redirections, then calls execve. grep writes into pipe 1, sort reads pipe 1 and writes pipe 2, and uniq reads pipe 2 and writes to the terminal."
    mark: {g: {text: "stdout → pipe 1", tone: info}, s: {text: "pipe 1 → pipe 2", tone: info}, u: {text: "pipe 2 → terminal", tone: info}}
  - caption: "All three run at the same time. bash doesn't wait for grep before starting sort; it waits for all three to end."
    mark: {bash: {text: waiting for all 3, tone: muted}}
  - caption: "grep finds no line with error and exits with status 1, as grep(1) documents. sort sees the end of its input and ends; so does uniq."
    mark: {g: {text: exit 1, tone: bad}, s: {text: exit 0, tone: ok}, u: {text: exit 0, tone: ok}}
  - caption: "The children are gone. The pipeline's status is uniq's, the last command: $? is 0, and grep's failure is hidden. With set -o pipefail, $? would be 1, grep's."
    del: [g, s, u]
    mark: {bash: {text: "$? 0, pipefail: 1", tone: warn}}
```

**pipefail.** By default, the manual says, a pipeline's status is the status of its last command. With the `pipefail` option on, it is "the value of the last (rightmost) command to exit with a non-zero status, or zero if all commands" succeed. It is off by default. You turn it on with:

```text
set -o pipefail
```

- `set` changes shell options in the current shell.
- `-o pipefail` turns on the option by its name; `set +o pipefail` turns it off again.

There is no output. Scripts in `bash-scripts-expansions` and `bash-scripts-functions-errors` start with `set -euo pipefail`, so a failure early in a pipe isn't lost.

```quiz
question: "A backup line reads tar -c /srv | gzip > backup.tgz. tar fails, gzip succeeds. Without pipefail, what does $? say?"
choices:
  - text: "0, because the pipeline's status is gzip's, the last command"
    correct: true
    why: "That is the default rule, and why scripts set -o pipefail: then the status would be tar's non-zero one."
  - text: "tar's non-zero status, because the first failure wins"
    why: "That is close to what pipefail gives (the rightmost failure), but pipefail is off by default."
  - text: "Nothing, because gzip ran before tar"
    why: "They run at the same time, connected by the pipe; bash waits for both."
```

## What goes wrong and how you'd see it

Each failure below has one step to blame, and one way to look at that step.

- **Command not found.** The name isn't an alias, function or builtin, and no `PATH` folder holds an executable file of that name. bash prints an error and `$?` is 127. Look at `echo "$PATH"` and `type -a name`. A common cause is a program installed in a folder that isn't on `PATH`; another is a script in the current folder typed without `./`, since bash searches only the folders `PATH` lists.
- **Found but not runnable.** The file exists but lacks execute permission, or its `#!` line names an interpreter that isn't there. The status is 126 for "not executable"; `shell-troubleshooting` takes the `#!` case apart.
- **The old program still runs.** bash's hash table points at a path you've changed. `type name` says it is hashed. `hash -r` clears the table; the `checkhash` option, off by default, makes bash check the remembered file exists before running it.
- **A glob matched nothing.** The program complains about a file whose name contains a `*`. That is the pattern, passed through unchanged. Check what the line becomes with `echo` in front, as `shell-files-expansion` does.
- **A file name split at a space.** `rm $f`, where `f` holds `my report.txt`, removes `my` and `report.txt`, or fails on both. The unquoted result of `$f` was split at station 3. Run the line after `set -x`, and bash prints the words it really passed; the fix is `"$f"`.
- **An alias hides a program.** A command behaves differently in your terminal than in a script. Aliases aren't expanded in non-interactive shells, and scripts are non-interactive, unless `expand_aliases` is set. `type -a name` lists the alias first; `\name` or `command name` runs the program itself.
- **A `cd` or variable that didn't stick.** It ran in a child or a subshell: a script, `( )`, `$( )` or a pipeline. Use `source`, or move the command out of the pipe.
- **A pipeline that "worked" but didn't.** An early command failed, and the last one succeeded. Turn on `pipefail`, or read each stage's status from the `PIPESTATUS` array, which the bash manual describes as "containing a list of exit status values from the commands in the most-recently-executed foreground pipeline".

## Check your understanding

1. You type `echo '$HOME'`, `echo "$HOME"` and `echo $HOME`. Which station of the expansion order decides how each one differs, and when would the last two give different results?

   <details class="deeper"><summary>Answer</summary>

   Single quotes switch off all expansion, so the first prints the five characters. The other two both expand `$HOME` at station 2. They differ only at stations 3 and 4: unquoted, the value is split at spaces and checked for glob characters. If `HOME` held a space or a `*`, the unquoted version would pass different words.

   </details>

2. On a machine you don't know, `ls` prints its listing differently in your terminal than inside a script. How would you find out why?

   <details class="deeper"><summary>Answer</summary>

   Run `type -a ls` in the terminal. If the first line says it is an alias, the alias's text holds the extra options, and scripts don't expand aliases. Confirm by running `\ls`, which skips the alias, then look for where the alias is defined in the startup files (`shell-environment-startup-files`).

   </details>

3. A script sets `LOGDIR=/var/log/app` without `export` and then runs a program that reads `LOGDIR`. The program sees nothing. Explain why, using what execve hands the program.

   <details class="deeper"><summary>Answer</summary>

   execve hands the new program only the environment array, and bash puts into it only variables marked for export. `LOGDIR` is a shell variable. `export LOGDIR`, or `LOGDIR=/var/log/app program`, puts it in the program's environment.

   </details>

4. Why can't `cd` be fixed by writing a better `cd` program, and which other commands share that reason?

   <details class="deeper"><summary>Answer</summary>

   A program runs in a child, and a child's folder change stays in the child. Anything that must change the shell itself has to run inside it: `cd`, `export`, `source`, `alias`, `set`, `exit`.

   </details>

5. A pipeline `cmd1 | cmd2 > out.txt` writes nothing to `out.txt`, and `$?` is 0. What are the two things you'd check first, and in what order?

   <details class="deeper"><summary>Answer</summary>

   First, `cmd1`'s status, which the default hides: `echo "${PIPESTATUS[@]}"` right after, or rerun with `set -o pipefail`. Then whether `cmd1` wrote to standard error instead of standard output, which the pipe doesn't carry unless you add `2>&1` before the `|`, or use `|&`.

   </details>

## Where you'll see this

- `shell-primer`: the steps in brief, and one `grep` line through every station.
- `shell-first-steps-commands`: your first commands, `$?` after a failure, and Ctrl-C stopping a child.
- `shell-first-steps-files-and-pipes`: pipes and redirection on real files.
- `shell-files-expansion`: globs, braces and quoting, with `echo` and `set -x` to see the words.
- `shell-text-streams`: file descriptors, the order of redirections, and here-documents.
- `shell-environment-docs`: `type`, builtins against programs, and `help`.
- `shell-environment-variables`: exported variables, `PATH` order and the hash table, measured.
- `shell-environment-startup-files`: where aliases and functions come from, and `source`.
- `shell-troubleshooting`: broken `PATH`, bad `#!` lines and the error each one prints.
- `bash-primer`: a script as a new process, `source` in the current shell, and exit codes.
- `bash-scripts-functions-errors`: strict error handling with `set -euo pipefail` in a script.
- `systemd-primer`: fork, exec and wait from the kernel's side, and process 1 at the top of the tree.

## Reference

- [GNU Bash Reference Manual 5.3, Shell Operation](https://www.gnu.org/software/bash/manual/html_node/Shell-Operation.html): the seven steps from reading a line to collecting the exit status, alias expansion while tokenizing (The big picture, Reading the line)
- [Bash manual, Definitions](https://www.gnu.org/software/bash/manual/html_node/Definitions.html): token, word, operator, metacharacter, builtin, exit status (Concepts, Reading the line)
- [Bash manual, Quoting](https://www.gnu.org/software/bash/manual/html_node/Quoting.html): backslash, single, double and dollar-single quotes, what double quotes keep special (Reading the line)
- [Bash manual, Aliases](https://www.gnu.org/software/bash/manual/html_node/Aliases.html): unquoted first word, `ls` aliased to `ls -F`, no second expansion, next-line rule, not expanded in non-interactive shells (Reading the line, Finding the command, What goes wrong)
- [Bash manual, Shell Expansions](https://www.gnu.org/software/bash/manual/html_node/Shell-Expansions.html) with its subsections on tilde expansion, command substitution, word splitting, filename expansion and quote removal: the order, which expansions add words, tilde results treated as quoted, trailing newlines removed, `nullglob` and `failglob` (The expansion order)
- [Bash manual, Command Search and Execution](https://www.gnu.org/software/bash/manual/html_node/Command-Search-and-Execution.html): function, builtin, hash table, `PATH`, slash in the name, `command_not_found_handle`, status 127 (Finding the command, What goes wrong)
- [Bash manual, Shell Builtin Commands](https://www.gnu.org/software/bash/manual/html_node/Shell-Builtin-Commands.html), [Bourne Shell Builtins](https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html) and [Bash Builtins](https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html): why builtins exist, `.`/`source`, `exec`, `export`, `hash`, `command`, `type` (Finding the command, Running it, Subshell or current shell)
- [Bash manual, Special Builtins](https://www.gnu.org/software/bash/manual/html_node/Special-Builtins.html): special builtins before functions in POSIX mode (Finding the command)
- [Bash manual, Command Execution Environment](https://www.gnu.org/software/bash/manual/html_node/Command-Execution-Environment.html) and [Environment](https://www.gnu.org/software/bash/manual/html_node/Environment.html): what a child inherits, subshells, builtins in pipelines, exported variables, `NAME=value command` (Running it, Subshell or current shell)
- [Bash manual, Exit Status](https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html): 0 to 255, 126, 127, 128+N, `$?`, `waitpid` (Running it)
- [Bash manual, Shell Scripts](https://www.gnu.org/software/bash/manual/html_node/Shell-Scripts.html): an executable script runs in a new instance of bash, the `#!` line (Running it, Subshell or current shell)
- [Bash manual, Redirections](https://www.gnu.org/software/bash/manual/html_node/Redirections.html) and [Pipelines](https://www.gnu.org/software/bash/manual/html_node/Pipelines.html): left-to-right order, `ls > dirlist 2>&1`, pipe connected before redirections, each command in its own subshell, the pipeline's status, `pipefail` (Redirections and pipelines)
- [Bash manual, The Set Builtin](https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html), [The Shopt Builtin](https://www.gnu.org/software/bash/manual/html_node/The-Shopt-Builtin.html) and [Bash Variables](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html): `-o pipefail` off by default, `checkhash`, `lastpipe`, `nullglob`, `failglob`, `PIPESTATUS` (Redirections and pipelines, What goes wrong)
- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html), Linux man-pages 6.20: duplicating the calling process, separate memory spaces, inherited file descriptors, return values (Running it, Redirections and pipelines)
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): replaces the program, does not return on success, `argv` and `envp`, file descriptors kept unless close-on-exec, interpreter scripts (Running it, Redirections and pipelines)
- [environ(7)](https://man7.org/linux/man-pages/man7/environ.7.html): the environment array, `name=value`, inherited on fork, `NAME=value command`, `PATH` searched beginning to end (Running it)
- [chdir(2)](https://man7.org/linux/man-pages/man2/chdir.2.html): changes the calling process's folder; a child inherits its parent's (Finding the command)
- [grep(1)](https://man7.org/linux/man-pages/man1/grep.1.html): exit status 0, 1 and 2 (Running it, Redirections and pipelines)
- [POSIX.1-2024, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html), sections 2.6 Word Expansions, 2.9.1.4 Command Search and Execution and 2.13 Shell Execution Environment: no brace expansion, special built-ins first, remembered locations, pipeline commands in subshells (The expansion order, Finding the command)
