# Streams: file descriptors, redirection and xargs

## Before you start

- `shell-first-steps-files-and-pipes`: `>`, `>>`, `2>`, pipes, `cat`, `wc`.
- `shell-files-tree`: absolute paths and `ls -l`, including the `l` type of a symbolic link.

Open a terminal on `srv1` from the topology; you are `root`. Everything in this lab happens on `srv1`.

## Scenario

The office server `srv1` runs a job called `nightly` that writes the night's reports. It causes three
small problems:

1. Its output is a muddle: progress messages and errors arrive together on the screen.
2. Its log has to be kept, but you also want to watch what it says.
3. A ticket asks you to compress three old logs, listed in a file.

In this lab you take a program's outputs apart and send each one where it belongs. You also write a
small script without an editor, and turn a list of names into a command.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

> **What's real here.** `srv1` is a lab container that shares the PYITE virtual machine's Linux
> kernel, so file descriptors, redirections, pipes and `/proc` are all real. `nightly` is a stand-in:
> a five-line script the lab installed as `/usr/local/bin/nightly`. It writes no reports and talks to
> no mail server; it just prints the same three progress lines and two problem lines every time you
> run it, so you can predict exactly what goes where. The logs in `/srv/archive` are small one-line
> files the lab made for the compression task.

## Concepts for this lab

### Three numbered doors

Lab `shell-first-steps-files-and-pipes` showed you `>`, `>>`, `2>` and `|`. This lab looks underneath
them.

Every running program is a **process**. The kernel keeps a small table of the files each process has
open. Each entry in that table has a number, its **file descriptor**. A program never writes "to the
screen" or "to a file". It writes to a number, and the kernel looks up where that number leads.

Three numbers are already open before a program's first line runs. Every Unix program follows this
convention:

| Number | Name | The program uses it for | Normally leads to |
|---|---|---|---|
| 0 | standard input (stdin) | reading its input | your terminal (the keyboard) |
| 1 | standard output (stdout) | its results | your terminal |
| 2 | standard error (stderr) | complaints and progress meant for a person | your terminal |

Think of them as three numbered doors in the program's room. The program only knows the door numbers.
The shell builds the room before the program moves in, and it decides what is behind each door.

### What a redirection does

When you type a command, bash starts a new process, sets up its file descriptors, and only then runs
the program in it. A **redirection** is an instruction for that set-up step:

| You write | The shell does, before the program starts |
|---|---|
| `> file` (short for `1> file`) | opens `file`, emptying it, and puts it behind door 1 |
| `>> file` | opens `file` for adding at the end, behind door 1 |
| `2> file` | the same for door 2 |
| `< file` | opens `file` for reading behind door 0 |
| `2>&1` | makes door 2 lead wherever door 1 leads **right now** |
| `cmd1 \| cmd2` | makes a pipe: door 1 of `cmd1` is its writing end, door 0 of `cmd2` its reading end |

The bash manual says redirections "are processed in the order they appear, from left to right". That
one sentence explains Part 1.

## Part 1 — File descriptors and the order of redirections

### The idea

`nightly` writes three progress lines to stdout and two problems to stderr. On screen they look like
one stream, but they leave the program through two different doors. To keep everything it said in one
file, you have to send both doors there. The order you write that in decides whether it works.

### See it

The kernel shows every process's table of doors under `/proc`. Each process has a number, its
process identifier (PID). The folder `/proc/<PID>/fd` holds one symbolic link per open file
descriptor, named by its number (proc(5)). `/proc/self` always means "the process reading it", so
`ls` can show its own doors:

```bash on:srv1
ls -l /proc/self/fd
```

```text
total 0
lrwx------ 1 root root 64 Dec 15 16:23 0 -> /dev/pts/1
lrwx------ 1 root root 64 Dec 15 16:23 1 -> /dev/pts/1
lrwx------ 1 root root 64 Dec 15 16:23 2 -> /dev/pts/1
lr-x------ 1 root root 64 Dec 15 16:23 3 -> /proc/128/fd
```

Each line is one door. Only two parts of a line matter here: the name just before `->` is the door
number, and the path after `->` is where that door leads. (The `l` at the start says the entry is a
symbolic link.)

`/dev/pts/1` is your terminal; yours may have another number. Doors 0, 1 and 2 all lead to it. Door 3
is `ls` itself, reading the directory it was asked to list; 128 was its PID.

Now let the shell redirect, and look again. The first line uses the order `> file 2>&1`, the third
the order `2>&1 > file`:

```bash on:srv1
ls -l /proc/self/fd > /tmp/fds.txt 2>&1
cat /tmp/fds.txt
ls -l /proc/self/fd 2>&1 > /tmp/fds2.txt
cat /tmp/fds2.txt
```

```text
l-wx------ 1 root root 64 Dec 15 16:23 1 -> /tmp/fds.txt
l-wx------ 1 root root 64 Dec 15 16:23 2 -> /tmp/fds.txt

l-wx------ 1 root root 64 Dec 15 16:23 1 -> /tmp/fds2.txt
lrwx------ 1 root root 64 Dec 15 16:23 2 -> /dev/pts/1
```

(Only the lines for doors 1 and 2 are shown.) With `> file 2>&1`, both doors led to the file. The
same two redirections in the other order left door 2 on the terminal.

```show
title: "The shell sets up nightly's doors from left to right"
text: "Step through nightly > /root/answers/nightly.out 2>&1, then the same redirections in the wrong order."
simplifies: "The shell's fork and exec are drawn as one start-up step; the terminal and the file are shown as two places a door can lead, not as the kernel's real tables."
stage:
  nodes:
    shell: {at: [60, 130], icon: "⌨", label: "bash"}
    nightly: {at: [280, 130], icon: "⚙", label: "nightly"}
    term: {at: [500, 40], icon: "🖥", label: "terminal /dev/pts/1"}
    file: {at: [500, 220], icon: "📄", label: "nightly.out"}
  links:
    - shell-nightly
    - nightly-term
    - nightly-file
tables:
  "nightly's file descriptors":
    columns: [fd, name, leads to]
    rows:
      - ["0", stdin, terminal]
      - ["1", stdout, terminal]
      - ["2", stderr, terminal]
simulate:
  - caption: "bash starts a new process for nightly. It inherits bash's three doors, which all lead to the terminal."
    send: [{from: shell, to: nightly, label: "start", color: "#1c7ed6"}]
  - caption: "> /root/answers/nightly.out comes first: the shell opens the file, empties it, and puts it behind door 1."
    tables: {"nightly's file descriptors": {set: [["1", stdout, nightly.out]]}}
    ports: {nightly:file: {text: "fd 1", tone: info}}
  - caption: "2>&1 comes next: door 2 is made to lead wherever door 1 leads now, which is the file. Both doors share one opening of it."
    tables: {"nightly's file descriptors": {set: [["2", stderr, "nightly.out (copy of 1)"]]}}
    ports: {nightly:file: {text: "fd 1 + fd 2", tone: ok}}
  - caption: "Only now does nightly run. Its progress lines and its errors go to the same place, in the order it writes them."
    send: [{from: nightly, to: file, label: "report…", color: "#2b8a3e"}, {from: nightly, to: file, label: "warning…", color: "#c92a2a", at: 0.5}]
  - caption: "The wrong order, 2>&1 > file: door 2 copies door 1 while door 1 still leads to the terminal, and only then does door 1 move to the file. The errors stay on screen."
    tables: {"nightly's file descriptors": {set: [["1", stdout, nightly.out], ["2", stderr, "terminal (copied too early)"]]}}
    ports: {nightly:file: {text: "fd 1", tone: info}, nightly:term: {text: "fd 2", tone: warn}}
    send: [{from: nightly, to: term, label: "warning…", color: "#c92a2a"}]
```

In the card, "fork and exec" are the two system calls bash uses to start a program: one makes the new
process, the other loads the program into it.

**Predict.** Run `nightly` with no redirection, then `nightly 2>&1 > /root/answers/nightly.out`. What appears on the screen the second time, and what is in the file?

**Task 1.** Capture everything `nightly` writes, errors included and in the order it wrote them, in `/root/answers/nightly.out`. Try the wrong order first, look, then the right one:

```bash on:srv1
nightly
nightly 2>&1 > /root/answers/nightly.out
cat /root/answers/nightly.out
nightly > /root/answers/nightly.out 2>&1
cat /root/answers/nightly.out
```

Line by line: run it plainly; run it with the wrong order and show the file; run it with the right
order and show the file again. Each `>` empties the file first, so the last `cat` shows only the last
run.

### What happened

With no redirection, all five lines reached the terminal, mixed. The wrong order printed the warning
and the error on screen, and the file held only the three progress lines. The right order put all
five into the file, three progress lines and two problems:

```text
nightly: report sales.csv written
nightly: warning: /srv/share/scans is not readable, skipped
nightly: report staff.csv written
nightly: error: mail server did not answer, reports not sent
nightly: done, 2 reports
```

`2>&1` doesn't mean "join stderr to stdout forever". It is a one-off copy of where door 1 leads at
that moment. bash duplicates descriptor 1 onto descriptor 2 (bash(1), "Duplicating File
Descriptors"), so both refer to the same open file. Bash also accepts `&> file` as a short form of
`> file 2>&1`.

Why not simply `> file 2> file`? Try it. The shell opens the file twice, and each opening keeps its
own position in the file, like two people writing on one page, each with their own pen and no idea
where the other is. The streams overwrite each other:

```bash on:srv1
nightly > /tmp/c 2> /tmp/c
cat /tmp/c
```

```text
nightly: warning: /srv/share/scansnightly: report staff.csv nightly:nightly: done, 2 reports
ot answer, reports not sent
```

<details class="deeper"><summary>Going deeper: how the lines got mangled</summary>

Both openings start at the beginning of the empty file. The first progress line goes in at the start
through door 1. Then the warning arrives through door 2, whose position is still at the start, so it
writes over the progress line. Each later line is written at its own door's position, partly over
lines from the other door. What is left is pieces of several lines.

</details>

With `2>&1`, the two doors share one opening and one position (dup(2)), so each line lands after the
previous one.

```quiz
question: "You run find / -name '*.conf' 2>&1 > found.txt. Where do the Permission denied messages go?"
choices:
  - text: "To the terminal"
    correct: true
    why: "2>&1 is applied first, when door 1 still leads to the terminal; then > moves only door 1 to found.txt."
  - text: "Into found.txt, mixed with the names"
    why: "That needs > found.txt 2>&1: the copy has to be made after door 1 points at the file."
  - text: "Nowhere: 2>&1 throws stderr away"
    why: "2>&1 copies a destination; only /dev/null throws output away."
```

```quiz
question: "What decides which of nightly's lines go into a file: nightly or the shell?"
choices:
  - text: "The shell, before nightly starts"
    correct: true
    why: "nightly only writes to doors 1 and 2; the shell already decided where those lead."
  - text: "nightly, by looking at the command line"
    why: "A program never sees its redirections: the shell removes them and sets up the doors itself."
```

## Part 2 — Throwing output away and keeping a copy: /dev/null and tee

### The idea

Two everyday wishes.

- "I don't want to see this at all." Send it to `/dev/null`. It is a **device file**: a name in the
  tree that leads to the kernel instead of a disk. It accepts every write and keeps nothing. Reading
  it gives "end of file" at once (null(4)).
- "I want to see it *and* keep it." A redirection can't do that, because a door leads to exactly one
  place. `tee` can. It reads its stdin and writes each piece both to its stdout and to every file you
  name. The name comes from a plumber's T-joint.

### See it

```bash on:srv1
ls -l /dev/null
wc -c /dev/null
nightly 2>/dev/null
```

```text
crw-rw-rw- 1 root root 1, 3 Dec 15 16:20 /dev/null
0 /dev/null
nightly: report sales.csv written
nightly: report staff.csv written
nightly: done, 2 reports
```

What the three commands showed:

- `ls -l`: the first letter `c` marks a character device, one kind of device file. Where a file's size
  would be, a device shows two numbers, `1, 3`, which identify the device to the kernel. The
  permissions `rw-rw-rw-` mean everyone may write to it.
- `wc -c` counts bytes: `/dev/null` holds 0, however much has been written to it.
- `nightly 2>/dev/null`: the three progress lines came through door 1 to the screen. The two problem
  lines went through door 2 into `/dev/null` and vanished.

`nightly`'s own log already has the lines of two earlier runs, three lines each:

```bash on:srv1
cat /var/log/nightly/nightly.log
```

```text
nightly: report sales.csv written
nightly: report staff.csv written
nightly: done, 2 reports
nightly: report sales.csv written
nightly: report staff.csv written
nightly: done, 2 reports
```

`tee FILE` empties `FILE` first, like `>`. `tee -a FILE` adds at the end, like `>>` (GNU Coreutils
manual).

```show
title: "stderr into /dev/null, stdout through tee into two places"
text: "Step through nightly 2>/dev/null | tee -a /var/log/nightly/nightly.log."
simplifies: "One line of each kind is drawn; the pipe's buffer, and tee reading in blocks rather than lines, are left out."
stage:
  nodes:
    nightly: {at: [60, 130], icon: "⚙", label: "nightly"}
    devnull: {at: [60, 260], icon: "🕳", label: "/dev/null"}
    tee: {at: [280, 130], icon: "⑂", label: "tee -a"}
    term: {at: [500, 40], icon: "🖥", label: "terminal"}
    log: {at: [500, 220], icon: "📄", label: "nightly.log"}
  links:
    - nightly-devnull
    - {nightly-tee: pipe}
    - tee-term
    - tee-log
tables:
  "nightly.log":
    columns: [line, text]
    rows:
      - ["1-6", "two earlier runs"]
simulate:
  - caption: "The shell makes a pipe: nightly's door 1 is its writing end and tee's door 0 its reading end. 2>/dev/null puts the null device behind nightly's door 2."
    ports: {nightly:devnull: {text: "fd 2", tone: muted}, nightly:tee: {text: "fd 1", tone: info}}
  - caption: "nightly writes a warning to door 2. The null device accepts it and keeps nothing."
    send: [{from: nightly, to: devnull, label: "warning…", color: "#c92a2a"}]
  - caption: "nightly writes a progress line to door 1. It goes into the pipe, and tee reads it."
    send: [{from: nightly, to: tee, label: "report…", color: "#2b8a3e"}]
  - caption: "tee writes what it read twice: to its own stdout, the terminal, and to the log, which -a opened for adding at the end."
    send: [{from: tee, to: term, label: "report…", color: "#2b8a3e"}, {from: tee, to: log, label: "report…", color: "#2b8a3e"}]
    tables: {"nightly.log": {set: [["7", "nightly: report sales.csv written"]]}}
```

**Predict.** What would `nightly 2>/dev/null | tee /var/log/nightly/nightly.log` (without `-a`) leave in the log?

**Task 2.** Add this run's progress lines, and only those, to the end of `nightly`'s log while watching them on screen:

```bash on:srv1
nightly 2>/dev/null | tee -a /var/log/nightly/nightly.log
wc -l /var/log/nightly/nightly.log
```

| Piece | Does |
|---|---|
| `2>/dev/null` | throws `nightly`'s problem lines away |
| `\|` | sends its progress lines into the pipe |
| `tee -a …nightly.log` | shows each line on screen and adds it to the end of the log |
| `wc -l …nightly.log` | counts the log's lines afterwards |

### What happened

The three progress lines appeared on screen, and the log grew from 6 lines to 9: the two earlier runs
plus this one. Without `-a`, `tee` would have emptied the log first and left 3 lines, and two runs of
history would be gone.

The pipe carries only door 1. So the errors would have reached the terminal even without
`2>/dev/null`; they never enter a pipe unless you write `2>&1` before the `|`.

Throwing stderr away is a habit worth questioning. Here the errors said the reports were never
mailed. A better home for them is a file of their own, `2>> /var/log/nightly/errors.log`, so the next
person can see what went wrong.

```quiz
question: "nightly | tee copy.txt prints all five lines on screen, but copy.txt holds only three. Why?"
choices:
  - text: "The pipe carries only stdout; the two errors went straight from nightly's door 2 to the terminal"
    correct: true
    why: "tee only sees what comes through its stdin, and only door 1 was connected to the pipe."
  - text: "tee drops lines that contain the word error"
    why: "tee copies everything it reads; it never looks at the content."
  - text: "copy.txt was emptied halfway through"
    why: "tee empties the file once, when it opens it at the start."
```

## Part 3 — Here-documents: input written into the command

### The idea

Sometimes the input a command needs is a few lines you already know: a short script, a piece of
configuration, a message. A **here-document** lets you write those lines right after the command.
You end them with a word of your choice, called the **delimiter**, on a line by itself. The shell
collects the lines and gives them to the command on its stdin (bash manual, Here Documents).

Combined with `cat > file`, that writes a file without opening an editor: `cat` copies its stdin,
the lines, to its stdout, the file.

### How expansion works inside one

How you write the delimiter decides whether the shell changes the lines first:

| You write | The shell, before giving the lines to the command | Use it for |
|---|---|---|
| `<<EOF` | expands `$variables`, `$(commands)` and backslashes in the lines | text that should contain this host's values now |
| `<<'EOF'` (any quoting of the word) | changes nothing | scripts and configuration that contain `$` of their own |

Two of those expansions appear below. `$(hostname)` is replaced by the output of the command
`hostname`, this machine's name. `$1` is the first argument given to a script; your interactive shell
was given none, so here `$1` is empty:

```bash on:srv1
cat <<EOF
echo "Hello, $1"
written on $(hostname)
EOF
```

```text
echo "Hello, "
written on srv1
```

The shell replaced `$1` with nothing and `$(hostname)` with `srv1` before `cat` saw the lines.

```show
title: "The shell reads a here-document before the command starts"
text: "Step through cat > /usr/local/bin/greet <<'EOF' with two lines and the closing EOF."
simplifies: "Where bash keeps the collected lines (a pipe or a temporary file, depending on their size) is left out; cat sees only its stdin either way."
stage:
  nodes:
    shell: {at: [60, 130], icon: "⌨", label: "bash"}
    cat: {at: [280, 130], icon: "⚙", label: "cat"}
    file: {at: [500, 130], icon: "📄", label: "/usr/local/bin/greet"}
  links:
    - {shell-cat: stdin}
    - {cat-file: stdout}
tables:
  "lines collected":
    columns: [line, "as typed", "cat receives"]
    rows: []
simulate:
  - caption: "The shell sees <<'EOF' and keeps reading lines from you, the prompt now >, until a line that is exactly EOF."
    tables: {"lines collected": {set: [["1", "#!/bin/sh", "#!/bin/sh"]]}}
  - caption: "The quoted 'EOF' means no expansion: $1 stays $1. With a bare EOF it would have become empty here, while you typed."
    tables: {"lines collected": {set: [["2", "echo \"Hello, $1\"", "echo \"Hello, $1\""]]}}
  - caption: "The EOF line ends the document and is not part of it. The shell sets up > greet and starts cat with the lines behind its door 0."
    send: [{from: shell, to: cat, label: "2 lines", color: "#1c7ed6"}]
  - caption: "cat copies its stdin to its stdout, which is the new file. $1 will only be filled in later, each time the script runs."
    send: [{from: cat, to: file, label: "2 lines", color: "#2b8a3e"}]
```

**Predict.** If you wrote the script below with `<<EOF` instead of `<<'EOF'`, what would `greet Ann` print?

**Task 3.** Write a script `/usr/local/bin/greet` that prints `Hello,` and the name it is given, make it executable, and run it:

```bash on:srv1
cat > /usr/local/bin/greet <<'EOF'
#!/bin/sh
echo "Hello, $1"
EOF
chmod 755 /usr/local/bin/greet
cat /usr/local/bin/greet
greet Ann
```

What each line does:

| Line | Does |
|---|---|
| `cat > /usr/local/bin/greet <<'EOF'` | starts the here-document; `cat` will write the lines into the new file |
| `#!/bin/sh` | the script's first line: it tells the kernel to run the file with the shell `/bin/sh` |
| `echo "Hello, $1"` | the script's work: print `Hello,` and its first argument |
| `EOF` | ends the here-document |
| `chmod 755 …` | makes the file executable: everyone may run it, only the owner may change it |
| `cat /usr/local/bin/greet` | shows what was written |
| `greet Ann` | runs the script with one argument, `Ann` |

`greet` runs by name because `/usr/local/bin` is one of the folders bash searches for commands, the
folders listed in `PATH` (the primer and `shell-environment-variables` explain it).

### What happened

`cat` showed `$1` in the file, untouched, and `greet Ann` printed `Hello, Ann`: when the script runs,
`$1` is its first argument.

With a bare `<<EOF`, the shell would have replaced `$1` while you typed, with your own shell's empty
first argument. The file would say `echo "Hello, "`, and `greet Ann` would print `Hello,` alone.

The closing word must be alone on its line. With a space after it, the shell doesn't recognise it and
keeps reading. `<<-EOF` also strips tab characters from the start of each line, so a here-document
inside an indented script can be indented with tabs.

```quiz
question: "A here-document writes a cron line that contains $(date +%F). You want the date worked out each time the job runs, not today. Which do you use?"
choices:
  - text: "<<'EOF', so the shell leaves $(date +%F) in the text"
    correct: true
    why: "Quoting the delimiter turns off all expansion, so the text is written exactly as typed."
  - text: "<<EOF, so the date is filled in"
    why: "The date would be filled in once, now, as you write the file."
  - text: "Either: the shell never expands inside a here-document"
    why: "It does, unless any part of the delimiter word is quoted."
```

## Part 4 — xargs: from lines of input to arguments

### The idea

Some programs read stdin: `grep`, `sort`, `wc`. Others only take **arguments**, the words after the
command name: `rm`, `gzip`, `mkdir`, `ls`. Piping a list into one of those does nothing useful,
because it never reads its door 0:

```bash on:srv1
echo /srv/archive/web-2026-12.log | ls
```

```text
answers
```

`ls` ignored the path coming down the pipe. With no arguments, it listed the current directory,
`/root`, which holds only the `answers` folder.

`xargs` is the adapter. It reads words from its stdin and runs a command with them as arguments (GNU
Findutils manual). Lab `shell-files-find` mentioned it after `find -print0`; here it reads an
ordinary list.

### How xargs splits its input

By default, `xargs` splits its input at spaces, tabs and newlines, and treats quotes and backslashes
specially. So a name with a space becomes two arguments. GNU `xargs -d '\n'` splits on newlines only
(`\n` is the newline), so each line is one argument. Other options you will use:

| Option | Does | Example |
|---|---|---|
| `-t` | prints each command on stderr before running it | see what it will do |
| `-n N` | at most N arguments per command | `xargs -n 2 echo` |
| `-I{}` | one command per line, `{}` replaced by the line | `xargs -I{} cp {} /backup/` |

The first line below shows the list the ticket gave you. The second feeds five one-letter lines to
`xargs -n 2 echo`, to show how it groups arguments:

```bash on:srv1
cat /srv/archive/compress.list
printf 'a\nb\nc\nd\ne\n' | xargs -n 2 echo
```

```text
/srv/archive/web-2026-11.log
/srv/archive/mail-2026-11.log
/srv/archive/old app.log
a b
c d
e
```

The list has three lines, and the third name contains a space. `xargs -n 2` ran `echo` three times:
with `a b`, with `c d`, and with the `e` left over.

```show
title: "xargs turns a list into one gzip command"
text: "Step through xargs reading compress.list, first with its default splitting, then with -d '\\n'."
simplifies: "xargs may split a very long list over several commands to stay under the system's argument size limit; three names fit in one."
stage:
  nodes:
    list: {at: [60, 130], icon: "📄", label: "compress.list"}
    xargs: {at: [280, 130], icon: "⚙", label: "xargs"}
    gzip: {at: [500, 130], icon: "🗜", label: "gzip"}
  links:
    - {list-xargs: stdin}
    - {xargs-gzip: args}
tables:
  "gzip's arguments":
    columns: [arg, value]
    rows: []
simulate:
  - caption: "xargs reads the three lines of compress.list on its stdin."
    send: [{from: list, to: xargs, label: "3 lines", color: "#1c7ed6"}]
  - caption: "By default it splits at every blank: old app.log becomes two words, /srv/archive/old and app.log."
    tables: {"gzip's arguments": {set: [["1", "…/web-2026-11.log"], ["2", "…/mail-2026-11.log"], ["3", "/srv/archive/old"], ["4", "app.log"]]}}
  - caption: "It runs gzip with four arguments. Two of them name files that don't exist."
    send: [{from: xargs, to: gzip, drop: "no such file", label: "4 args", color: "#c92a2a"}]
  - caption: "With -d '\\n', only a newline separates arguments, so the third line stays one name."
    tables: {"gzip's arguments": {set: [["3", "/srv/archive/old app.log"]], del: ["4"]}}
    send: [{from: xargs, to: gzip, label: "3 args", color: "#2b8a3e"}]
```

**Predict.** What will `xargs -t gzip < /srv/archive/compress.list` do with the third line?

**Task 4.** Compress exactly the logs listed in `/srv/archive/compress.list`, and nothing else:

```bash on:srv1
xargs -t -d '\n' gzip < /srv/archive/compress.list
ls -l /srv/archive
```

| Piece | Does |
|---|---|
| `xargs` | builds a command from the words it reads |
| `-t` | prints that command before running it |
| `-d '\n'` | one argument per line, so `old app.log` stays whole |
| `gzip` | the command to build: it compresses each file it is given, replacing `name` with `name.gz` |
| `< /srv/archive/compress.list` | puts the list behind `xargs`'s door 0 |
| `ls -l /srv/archive` | shows the folder afterwards |

### What happened

`-t` printed the command `xargs` built, one `gzip` with three arguments:

```text
gzip /srv/archive/web-2026-11.log /srv/archive/mail-2026-11.log '/srv/archive/old app.log'
```

The quotes around the third name show it is one argument. `ls -l` then shows the three listed logs as
`.gz` files, while `web-2026-12.log`, which wasn't on the list, is untouched.

Had you run plain `xargs -t gzip`, the third name would have been split. `gzip` would have said
`/srv/archive/old: No such file or directory` and `app.log: No such file or directory`. `xargs` would
then have ended with status 123. Every command ends with a number, its exit status, where 0 means
success; 123 is `xargs`'s signal that a command it ran failed.

`xargs` read its list through door 0 from a `<` redirection. That is Part 1 again: the same tools,
combined.

```quiz
question: "You run cat names.txt | xargs rm, and one line of names.txt is my report.txt. What does rm try to delete?"
choices:
  - text: "Two files, my and report.txt"
    correct: true
    why: "xargs splits on blanks by default, so the line becomes two arguments; xargs -d '\\n' keeps it whole."
  - text: "The file my report.txt"
    why: "Only if xargs splits on newlines alone (-d '\\n') or the list is NUL-separated (-0)."
  - text: "Nothing: rm doesn't read its stdin"
    why: "That is true of rm, which is exactly why xargs turns the list into arguments for it."
```

## Verify

```console
labctl check shell-text-streams
```

The **Checks** panel runs the same checks.

## Security lens

- `2>/dev/null` hides evidence as well as noise. An attacker's script may silence its errors the same
  way, and so can a careless scheduled (cron) job that fails every night unseen.
- A list fed to `xargs rm` is a list of things to delete. A file name with a space, or one that starts
  with `-`, can make it delete something else. Read the list first, use `-t`, and prefer
  `find -print0 | xargs -0` for names you didn't write.
- A here-document with an unquoted delimiter runs `$(...)` while you write it. Pasting text from a
  web page into `<<EOF` can run commands hidden in it; quote the delimiter.
- Notice it: `ls -l /proc/<PID>/fd` shows which files a running process has open, including a log it
  is writing to that you didn't expect.

## Further consideration

1. A service started by systemd has no terminal. Where would you expect its doors 1 and 2 to lead, and how could you check with `/proc`?
2. `tee` can write to a file you can't write to if it runs with more privilege than you, as in `echo line | sudo tee -a /etc/hosts`. Why does `sudo echo line >> /etc/hosts` not work?
3. A script you inherit ends every command with `> /dev/null 2>&1`. What would you change before you trust it to run unattended, and what would you lose by changing nothing?

## Reference

- [GNU Bash manual, Redirections](https://www.gnu.org/software/bash/manual/html_node/Redirections.html): left-to-right processing, `>`, `>>`, `2>&1` and its ordering example, `&>`, here-documents, quoted delimiters and `<<-` (Concepts, Parts 1 and 3)
- [proc(5), /proc/pid/fd](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html): one symbolic link per open file descriptor (Part 1)
- [dup(2)](https://man7.org/linux/man-pages/man2/dup.2.html) and [open(2)](https://man7.org/linux/man-pages/man2/open.2.html): a duplicated descriptor shares the open file description and its offset; two opens have separate offsets (Part 1)
- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html) and [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): making a new process and loading a program into it; a script's `#!` first line naming its interpreter (Part 1 card, Part 3)
- [stdin(3)](https://man7.org/linux/man-pages/man3/stdin.3.html): descriptors 0, 1 and 2 and their conventional use (Concepts)
- [null(4)](https://man7.org/linux/man-pages/man4/null.4.html): `/dev/null` discards writes and reads as end of file; a character device with numbers 1, 3 (Part 2)
- [GNU Coreutils manual, `tee` invocation](https://www.gnu.org/software/coreutils/manual/html_node/tee-invocation.html): copying stdin to stdout and files, `-a` (Part 2)
- [GNU Bash manual, Positional Parameters](https://www.gnu.org/software/bash/manual/html_node/Positional-Parameters.html) and [Command Substitution](https://www.gnu.org/software/bash/manual/html_node/Command-Substitution.html): `$1` and `$(…)` (Part 3)
- [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html): the numeric mode 755 (Part 3)
- [GNU Findutils manual, Invoking xargs](https://www.gnu.org/software/findutils/manual/html_node/find_html/Invoking-xargs.html): default splitting, `-d`, `-t`, `-n`, `-I`, exit status 123 (Part 4)
- [GNU Gzip manual](https://www.gnu.org/software/gzip/manual/gzip.html): each file replaced by one with the `.gz` extension (Part 4)
