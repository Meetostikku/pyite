# Linux, the shell and the file tree

When you type a command on a Linux server, it feels like you are talking straight to the machine.
In reality, several separate pieces sit between your keyboard and the disk. If a command fails with
"file not found", removes the wrong files, or ignores Ctrl-C, you need to know which piece did what.

Here is the plain picture. Your **terminal** reads your keys and draws characters on screen. The
**shell** reads each line, rewrites shortcuts like `*.log`, and asks the **kernel** to start a
program. The kernel owns the hardware and treats almost everything—files, directories, devices, and
even pipes between programs—as one tree starting at `/`.

In `basics-linux` you opened a terminal, moved around that tree, piped commands together, and wrote
a small script. That was enough to run the network labs. This module takes you to the level a
server administrator uses every day. You will see how the shell rewrites a line, what a file really
is, where system files live, and how to find and filter text at scale. This lesson has nothing to
run. It gives you the mental map that the labs then show live on `srv1`, a Debian server, and
`ws1`, a workstation next to it.

Here is where the module sits. Each box is a series of short labs on the same two hosts.

```mermaid
flowchart TD
  B["basics-linux<br/>(01-basics, done)"] --> P["shell-primer<br/>(this lesson)"]
  P --> F["shell-files<br/>the tree, names, links"]
  F --> T["shell-text<br/>streams, grep, filters"]
  T --> E["shell-environment<br/>help, variables, archives"]
  E --> X["shell-troubleshooting"]
  X --> U["26 users and<br/>27 systemd"]
```

## The kernel and everything else

If every program could write straight to a disk or grab a network card, one bug would corrupt
another program's data. Linux avoids that by splitting the system into two layers, much like a
restaurant.

The **kernel** is the kitchen: only the cooks touch the stoves and knives. The ordinary programs
you run are the waiters. A waiter cannot cook, but can pass an order through the hatch and carry
back what comes out. A waiter who asks for something not on the menu, or for another table's food,
gets told no.

Strictly speaking, "Linux" names just that first layer, the kernel. Its own documentation calls it
"a clone of the operating system Unix, written from scratch by Linus Torvalds" with help from many
others. The kernel owns the hardware. It decides which program gets the processor next, hands out
memory, keeps the file systems, and drives the network cards. It also refuses anything a program
is not allowed to do.

No ordinary program touches a disk or a network card itself; it asks the kernel. Those requests are
**system calls**. The Linux manual calls them "the fundamental interface between an application and
the Linux kernel".

Everything outside the kernel is the **userland** (or user space): the ordinary programs the kernel
runs. Your shell is one of them. Basic tools such as `ls`, `cp` and `mkdir` come from GNU's Not
Unix (GNU) coreutils, a separate project, and bash itself is GNU's shell.

A running program is called a **process**, and each one gets a number. Process 1, the first program
the kernel starts at boot, is **systemd** on most servers today. It describes itself as "a system
and service manager". As process 1, it brings up and looks after every other service. Module 27 is
all about it.

```show
title: What happens when you run ls /etc
text: Step through who asks whom. The arrows into the kernel are system calls.
simplifies: The terminal's link to bash really runs through a pseudoterminal inside the kernel (next section); the many small system calls ls makes are shown as one request each.
stage:
  nodes:
    term: {at: [60, 60], icon: "🖥", label: terminal}
    bash: {at: [300, 60], icon: "🐚", label: bash}
    ls: {at: [540, 60], icon: "⚙", label: ls process}
    kernel: {at: [300, 230], icon: "🧠", label: kernel}
    disk: {at: [540, 230], icon: "💽", label: disk}
  links:
    - term-kernel
    - bash-kernel
    - ls-kernel
    - kernel-disk
tables:
  "who did what":
    columns: [step, program, asked the kernel to]
    rows: []
simulate:
  - caption: You type ls /etc and press Enter. The terminal hands the keystrokes to the kernel, which passes them to bash, the program reading the terminal.
    send: [{path: [term, kernel, bash], label: "ls /etc ⏎", color: "#e8590c"}]
    tables: {"who did what": {set: [[1, terminal, "pass my keystrokes on"]]}}
  - caption: bash finds a program file called ls in the folders of PATH, /usr/bin/ls, and asks the kernel to start it as a new process with the argument /etc. Then it waits.
    send: [{from: bash, to: kernel, label: "start /usr/bin/ls", color: "#1c7ed6"}]
    tables: {"who did what": {set: [[2, bash, "start /usr/bin/ls /etc"]]}}
    ports: {bash:kernel: {text: waiting, tone: muted}}
  - caption: ls can't read the disk itself. It asks the kernel for the entries of the directory /etc, and the kernel reads them from the file system.
    send:
      - {from: ls, to: kernel, label: "read dir /etc", color: "#1c7ed6"}
      - {from: kernel, to: disk, label: read, color: "#1c7ed6", at: 0.6}
    tables: {"who did what": {set: [[3, ls, "list the entries of /etc"]]}}
  - caption: ls sorts the names and writes them to its output. Its output is the terminal, so the kernel carries the text there and the terminal draws it.
    send: [{path: [ls, kernel, term], label: "names…", color: "#c2255c"}]
    tables: {"who did what": {set: [[4, ls, "write this text to my output"]]}}
  - caption: ls exits with status 0, success. The kernel tells bash, which stops waiting and prints the next prompt.
    send: [{from: kernel, to: bash, label: "ls exited: 0", color: "#2b8a3e"}]
    ports: {bash:kernel: null}
    tables: {"who did what": {set: [[5, bash, "(told: ls has finished)"]]}}
```

```quiz
question: "A program wants to read a file on the disk. What does it do?"
choices:
  - text: "It asks the kernel with a system call, and the kernel reads the disk and checks it's allowed"
    correct: true
    why: "Only the kernel drives the hardware and checks permissions. Every program, root's included, goes through system calls."
  - text: "It reads the disk's blocks itself, if it's running as root"
    why: "Root may ask for more, but still asks: the request is a system call either way."
  - text: "It asks the shell to read it"
    why: "The shell is an ordinary program too. It started the program, but has no part in its file reads."
```

## Distributions: one kernel, different choices

A kernel alone is not a system you can log in to. A **distribution** packs the Linux kernel with a
userland—the shell, GNU tools, systemd, libraries, and servers. It also chooses how you install
software, which security module restricts what each program can access, and how often new versions
ship.

Instead of downloading installers by hand, Linux distributions use a **package manager**. It fetches
software from trusted **repositories** (online catalogues) and automatically installs any
**dependencies** (other packages a program needs). Two distribution families run most servers you
will meet, and these labs use the first.

| | Debian, Ubuntu | Red Hat Enterprise Linux (RHEL), CentOS Stream, Fedora |
|---|---|---|
| Package file | `.deb` | RPM Package Manager (RPM) package (`.rpm`) |
| Low-level tool | `dpkg` unpacks and installs one package | `rpm` |
| Package manager | Advanced Package Tool (APT, run as `apt`): fetches from repositories, resolves dependencies | `dnf`: fetches from repositories, resolves dependencies on RPM systems |
| Releases | Debian stable: "typically over 1 year between releases", five years of life (three of full support, two of Long Term Support (LTS)). Ubuntu: a release every six months, and an LTS every two years with five years of security maintenance | RHEL: a ten-year life cycle per major version. Fedora feeds CentOS Stream, and CentOS Stream becomes the next RHEL minor release |
| Security module | AppArmor on Ubuntu ("installed and loaded by default") | Security-Enhanced Linux (SELinux); the Red Hat Certified System Administrator (RHCSA) exam asks you to set its enforcing and permissive modes |

What does **not** differ is just as important. Both families run the Linux kernel, the same bash,
the same GNU coreutils, `grep` and `sed`, the same systemd, and the same file tree. That is why the
shell skills in this module carry over: `grep -c error /var/log/...` works the same on Debian and
RHEL (`grep` searches a file for lines matching `error`, and `-c` counts those lines instead of
printing them; you run `grep -c` in `shell-text-regex`). What changes is mostly the package tool,
some package and config file names, and which security module is switched on.

<details class="deeper"><summary>Going deeper: how a Debian release is made</summary>

Debian keeps three distributions at once. New packages arrive in **unstable** (always called
*sid*), where developers work. After "some degree of testing in unstable", a package moves into
**testing** once it installs cleanly and has fewer release-critical bugs than the unstable version.

Before a release, testing is **frozen**: only fixes for release-critical bugs may still come in.
When the bug count is low enough, the frozen testing "is declared stable and released with a
version number". The current stable is Debian 13, *trixie*, which is what `srv1` runs.

</details>

```show
title: Two ways a release is made
text: Debian moves packages through three distributions; Red Hat develops RHEL in public in CentOS Stream.
simplifies: Each family is reduced to three boxes; freezes, point releases and oldstable are not shown.
stage:
  nodes:
    sid: {at: [60, 60], icon: "🧪", label: unstable (sid)}
    testing: {at: [300, 60], icon: "🔍", label: testing}
    stable: {at: [540, 60], icon: "🏠", label: stable (13)}
    fedora: {at: [60, 230], icon: "🧪", label: Fedora}
    stream: {at: [300, 230], icon: "🔍", label: CentOS Stream}
    rhel: {at: [540, 230], icon: "🏢", label: RHEL}
  links: [sid-testing, testing-stable, fedora-stream, stream-rhel]
simulate:
  - caption: A Debian developer uploads a new version of a package. It lands in unstable, where active development happens.
    ports: {sid:testing: {text: new version, tone: info}}
  - caption: Once it has been tested in unstable, installs cleanly and has fewer release-critical bugs, it moves into testing.
    send: [{from: sid, to: testing, label: "package 1.2", color: "#2b8a3e"}]
    ports: {sid:testing: null, testing:stable: {text: frozen later, tone: warn}}
  - caption: At release time testing is frozen, then declared the new stable. Servers run stable.
    send: [{from: testing, to: stable, label: release, color: "#2b8a3e"}]
    ports: {testing:stable: null}
  - caption: On the Red Hat side, Fedora is the upstream project future RHEL major releases are based on.
    send: [{from: fedora, to: stream, label: "next major's base", color: "#1c7ed6"}]
  - caption: Red Hat develops RHEL's source code in CentOS Stream, and Stream's code becomes the next RHEL minor release.
    send: [{from: stream, to: rhel, label: "next minor", color: "#2b8a3e"}]
```

```quiz
question: "You learn grep, sed and the file tree on Debian. What changes when you log in to a RHEL server?"
choices:
  - text: "Mostly the package tools (dnf and rpm instead of apt and dpkg), some package names and the security module"
    correct: true
    why: "Both families use the same kernel, bash, GNU tools, systemd and file tree; packaging and defaults are where they differ."
  - text: "Everything: RHEL runs a different kernel and a different shell"
    why: "Both run the Linux kernel and bash; the shell commands of this module work on both."
  - text: "Nothing at all"
    why: "Installing software is different: .rpm packages and dnf on RHEL, .deb packages and apt on Debian."
```

## The terminal, the shell, and the programs it starts

When you run `ping` and press Ctrl-C to stop it, `ping` exits while your shell stays open. That
works because three separate things meet every time you type, and their names are easy to mix up.

* The **terminal** draws characters and reads your keys. Once it was a physical device on a serial
  cable; today it is a program, such as a terminal window, the PYITE console, or a remote Secure
  Shell (SSH) session (`ssh`). It has no idea what a command is.
* The **shell** (bash on `srv1`) reads lines from the terminal, works out what you meant, starts
  programs, and waits for them. It is just an ordinary program connected to the terminal.
* The **programs** the shell starts (`ls`, `grep`, `ping`) share that same terminal. While one runs
  in the foreground, your keystrokes go to it, not to the shell.

Between the terminal program and bash sits a **pseudoterminal** inside the kernel. It is a pair of
virtual devices: whatever the terminal writes into one end arrives at the other "as though it was
input typed on a terminal".

The kernel's terminal driver also watches for special keys. The one you use most is **Ctrl-C**. It
is not sent to the running program as text. Instead, the kernel turns it into an interrupt
**signal** (`SIGINT`), a short message telling a process to stop.

The kernel delivers `SIGINT` only to the terminal's **foreground process group**, which is the
program you are running right now. An interactive bash puts each command it starts into a process
group of its own, so bash itself is not hit.

```show
title: Who stops ping when you press Ctrl-C
text: The terminal, the kernel's terminal driver, bash and ping each play a part.
simplifies: The pseudoterminal's two ends are drawn as one kernel box; ping's packets on the network are left out.
stage:
  nodes:
    term: {at: [60, 140], icon: "🖥", label: terminal}
    pty: {at: [300, 140], icon: "🧠", label: kernel tty driver}
    bash: {at: [540, 50], icon: "🐚", label: bash}
    ping: {at: [540, 230], icon: "⚙", label: ping}
  links: [term-pty, pty-bash, pty-ping, bash-ping]
tables:
  "the terminal's foreground":
    columns: [who, gets your keys and Ctrl-C]
    rows:
      - [bash, "yes"]
      - [ping, "-"]
simulate:
  - caption: You type ping 192.168.1.20 and press Enter. The keys go through the kernel's terminal driver to bash, which is in the foreground.
    send: [{path: [term, pty, bash], label: "ping … ⏎", color: "#e8590c"}]
  - caption: bash starts ping as a new process in a process group of its own, makes that group the terminal's foreground, and waits.
    send: [{from: bash, to: ping, label: start, color: "#1c7ed6"}]
    tables: {"the terminal's foreground": {set: [[bash, "no (waiting)"], [ping, "yes"]]}}
  - caption: ping writes a line per reply to its output, which is the same terminal it inherited from bash.
    send: [{path: [ping, pty, term], label: "a reply line", color: "#c2255c"}]
  - caption: You press Ctrl-C. The terminal writes the interrupt character into the pseudoterminal, and the terminal driver turns it into a SIGINT for the foreground group. Only ping gets it.
    send: [{from: term, to: pty, label: "Ctrl-C", color: "#c92a2a"}, {from: pty, to: ping, label: SIGINT, color: "#c92a2a", at: 0.6}]
  - caption: ping prints its summary and exits. bash, which never got the signal, takes the foreground back and prints a new prompt.
    send: [{from: ping, to: bash, label: exited, color: "#2b8a3e"}]
    tables: {"the terminal's foreground": {set: [[bash, "yes"], [ping, "-"]]}}
```

```quiz
question: "Why doesn't Ctrl-C close your shell when it stops a running ping?"
choices:
  - text: "The kernel sends SIGINT only to the terminal's foreground process group, and bash put ping in a group of its own"
    correct: true
    why: "That's job control: the foreground group gets keyboard signals; bash, waiting in the background, doesn't."
  - text: "bash reads the Ctrl-C and kills ping on your behalf"
    why: "The kernel's terminal driver makes the signal; bash isn't asked."
  - text: "The terminal window sends a kill command to ping by its process number"
    why: "The terminal only writes the interrupt character. It doesn't know which processes exist."
```

## How bash reads a line

The most useful thing to know about the shell is that **the command never sees what you typed**.
bash rewrites the line first, and the program receives only the result. When `rm *.log` removes
twelve files, `rm` never saw a star. bash replaced `*.log` with twelve file names before `rm` even
started. Most shell surprises come from one of those rewriting steps happening when you did not
expect it.

The bash manual lists the steps, and their order matters:

1. **Read and split the line into words and operators.** Spaces separate words, unless they are
   quoted. Operators such as `|`, `>`, `;` and `&` end a word even without spaces.
2. **Set aside** redirections (such as `> file`, which sends output to a file instead of the
   terminal) and any temporary variable assignments placed in front of the command.
3. **Expand** each remaining word, strictly in this order:
   - brace expansion (`{a,b}`, generating one word per item in the list);
   - left to right: tilde (`~`, your home directory), parameter and variable (`$WORD`, the value
     stored in a variable), arithmetic (`$((...))`, a math calculation), and command substitution
     (`$(...)`, the output of another command);
   - word splitting (cutting unquoted expansion results at spaces);
   - pathname expansion, also called **globbing** (matching patterns such as `*.log` against real
     files);
   - quote removal last of all.
4. **Perform the redirections**, so the command's input and output go where you asked.
5. **Find the command**: a shell function, a built-in command, or a program file in one of the
   folders listed in the `PATH` variable (the list of directories bash searches for programs).
6. **Run it** with the expanded words as its arguments, and wait for its exit status.

```mermaid
flowchart TD
  A["read the line"] --> B["split into words<br/>and operators"]
  B --> C["brace<br/>{a,b}"]
  C --> D["tilde, $variables,<br/>$((maths)), $(commands)"]
  D --> E["word splitting<br/>(unquoted results only)"]
  E --> F["pathname expansion<br/>*, ?, [...]"]
  F --> G["quote removal"]
  G --> H["redirections"]
  H --> I["find the command<br/>and run it"]
```

Three rules explain most of what you will meet. First, only three steps can turn one word into
several: brace expansion, word splitting, and pathname expansion.

Second, **word splitting** only touches the results of `$variables`, `$(commands)` and arithmetic
that were *not* inside double quotes. A variable holding `a   b` becomes two words when unquoted,
but stays one word as `"$x"`.

Third, a filename pattern (a **glob** such as `*.log`) that matches nothing is left as typed by
default. That is why a command can end up receiving a literal `*.log`.

Watch one line go through. Suppose `alice`'s home is `/home/alice`, the variable `WORD` holds
`error`, and `~/logs` contains `web-1.log`, `web-2.log` and `db-1.log`. She types:

```
grep -c "$WORD" ~/logs/{web,db}-*.log > count.txt
```

This command counts how many lines contain `error` in each web and database log file, and saves the
counts to `count.txt` instead of printing them on screen. You practice each piece of this line in
`shell-files-expansion`, `shell-text-streams`, and `shell-text-regex`.

| Part | What it does |
|---|---|
| `grep` | Searches files for lines matching a text pattern. |
| `-c` | Counts matching lines in each file instead of printing the lines themselves. |
| `"$WORD"` | Inserts the value of `WORD` (`error`); double quotes prevent word splitting if the value contained spaces. |
| `~/logs/{web,db}-*.log` | Targets the log files: `~` is Alice's home directory, `{web,db}` expands to both prefixes, and `*.log` matches every `.log` file with those prefixes. |
| `> count.txt` | Redirects standard output into `count.txt`, creating or overwriting the file. |

```show
title: One line, from what you type to what grep receives
text: Step through bash's steps and watch the list of words change.
simplifies: bash really performs the redirection in the new process just before it becomes grep; here it is one step, and the system calls are drawn as single arrows.
stage:
  nodes:
    alice: {at: [60, 60], icon: "👤", label: alice types}
    bash: {at: [300, 60], icon: "🐚", label: bash}
    kernel: {at: [300, 230], icon: "🧠", label: kernel}
    grep: {at: [540, 60], icon: "⚙", label: /usr/bin/grep}
    file: {at: [540, 230], icon: "📄", label: count.txt}
  links: [alice-bash, bash-kernel, kernel-grep, kernel-file]
tables:
  "the words":
    columns: ["#", word]
    rows: []
simulate:
  - caption: bash reads the line and splits it at unquoted spaces. The > is an operator, so "> count.txt" is set aside as a redirection for later. Four words remain.
    send: [{from: alice, to: bash, label: "the line ⏎", color: "#e8590c"}]
    tables: {"the words": {set: [["1", grep], ["2", "-c"], ["3", "\"$WORD\""], ["4", "~/logs/{web,db}-*.log"], ["later", "> count.txt"]]}}
  - caption: Brace expansion makes one word per choice inside the braces. Word 4 becomes two words. Nothing is checked against the disk yet.
    tables: {"the words": {set: [["4", "~/logs/web-*.log"], ["5", "~/logs/db-*.log"]]}}
  - caption: Tilde and variable expansion. ~ at the start of a word becomes alice's home, and $WORD becomes error. The double quotes are still there.
    tables: {"the words": {set: [["3", "\"error\""], ["4", "/home/alice/logs/web-*.log"], ["5", "/home/alice/logs/db-*.log"]]}}
  - caption: Word splitting looks only at unquoted results of expansions. The one expansion here, $WORD, was inside double quotes, so nothing is split.
    ports: {bash:alice: {text: no split, tone: muted}}
  - caption: Pathname expansion. Each word with an unquoted * is a pattern, replaced by the sorted names that match. Now there are six words.
    ports: {bash:alice: null}
    tables: {"the words": {set: [["4", "/home/alice/logs/web-1.log"], ["5", "/home/alice/logs/web-2.log"], ["6", "/home/alice/logs/db-1.log"]]}}
  - caption: Quote removal takes away the quote characters you typed. Word 3 is now plain error.
    tables: {"the words": {set: [["3", error]]}}
  - caption: The redirection. bash has the kernel open count.txt for writing, emptying it first, and makes it the command's standard output.
    send: [{path: [bash, kernel, file], label: "open count.txt", color: "#1c7ed6"}]
    tables: {"the words": {del: ["later"]}}
    ports: {file:kernel: {text: stdout, tone: info}}
  - caption: grep is not a function or a builtin, so bash searches PATH and finds /usr/bin/grep. The kernel starts it with the six words; grep never saw a brace, a tilde, a $ or a star.
    send: [{path: [bash, kernel, grep], label: "6 arguments", color: "#2b8a3e"}]
```

You can always inspect the final words before a command acts on them. Put `echo` in front of a line
to print the expanded arguments as text instead of running the command. Or run `set -x` (`set`
changes shell options, and `-x` turns on tracing) so bash prints each command after expansion with
a `+` in front before running it; `set +x` turns tracing back off. You run both in
`shell-files-expansion` and `shell-files-find`.

```quiz
question: "A variable F holds 'my report.txt' (with a space). Which line hands rm exactly one argument?"
choices:
  - text: "rm \"$F\""
    correct: true
    why: "Inside double quotes the result of $F isn't word-split, so it stays one word: my report.txt."
  - text: "rm $F"
    why: "Unquoted, the result is split at the space into my and report.txt, and rm tries to remove two files."
  - text: "rm '$F'"
    why: "Single quotes stop expansion completely: rm gets the three characters $F."
```

```quiz
question: "In ~/logs there are no files ending in .txt. What does ls ~/logs/*.txt give ls, by default?"
choices:
  - text: "The word /home/alice/logs/*.txt with the star still in it, so ls says no such file"
    correct: true
    why: "Tilde expansion still happens, but a glob that matches nothing is left unchanged unless nullglob is set."
  - text: "No arguments at all, so ls lists the current directory"
    why: "That's what the nullglob option does, and it's off by default."
  - text: "An error from bash before ls runs"
    why: "Only with the failglob option set; by default bash passes the pattern through."
```

## Everything is a file (until it isn't)

If a program needed separate code to read from a disk, a keyboard, and another program, small tools
could not be wired together. Unix's best-known idea avoids that: almost everything looks like a
**file**. It has a name in the tree, and a program can open, read, and write it with the same few
system calls.

When a program opens something, the kernel hands back a small number called a **file descriptor**.
From then on, reading and writing work the same whatever sits behind that number. Every program
starts with three file descriptors already open: `0` for standard input (stdin), `1` for standard
output (stdout), and `2` for standard error (stderr).

| What it is | Looks like | Behind it |
|---|---|---|
| A regular file | `/etc/hostname` | bytes on a disk |
| A directory | `/var/log` | a list of names, each pointing at a file's internal record on disk (its **inode**) |
| A device | `/dev/null` | the kernel: writes are thrown away, reads return end of file |
| Kernel information | `/proc/1/status`, `/sys/class/net` | no disk at all: the kernel makes up the contents when you read |
| A pipe | the `\|` in a pipeline | a one-way channel in the kernel with two file descriptors, one per end |
| Your terminal | `/dev/pts/0` | the pseudoterminal from the previous section |

That is why a pipeline works with any program. `grep` writes to file descriptor 1 the same way
whether it points to the terminal, a file, or a pipe into `sort`. It is also why so much of Linux
can be inspected with `cat`: `/proc` is described as "a pseudo-filesystem which provides an
interface to kernel data structures".

Where the idea stops being true matters too. A **network interface** such as `eth1` has no file in
`/dev`. Instead, a program creates a **socket** with its own system call and names the interface
through it. A socket is not opened from a path, though it still returns a file descriptor.
`/sys/class/net` does list the interfaces as links into the kernel's device tree, but only for
reading settings, not for sending packets. Network connections are sockets too. So "everything is a
file descriptor once you have it" is nearer the truth than "everything has a file name".

```show
title: Same write, four destinations
text: grep always writes its results to file descriptor 1. What fd 1 is was decided before grep started.
simplifies: The four runs are drawn side by side; each would be a separate command line.
stage:
  nodes:
    grep: {at: [60, 140], icon: "⚙", label: "grep (fd 1)"}
    kernel: {at: [280, 140], icon: "🧠", label: kernel}
    tty: {at: [520, 20], icon: "🖥", label: /dev/pts/0}
    file: {at: [520, 105], icon: "📄", label: count.txt}
    devnull: {at: [520, 190], icon: "🕳", label: /dev/null}
    sort: {at: [520, 275], icon: "⚙", label: sort via pipe}
  links: [grep-kernel, kernel-tty, kernel-file, kernel-devnull, kernel-sort]
simulate:
  - caption: No redirection. fd 1 is the terminal bash was using, so the lines appear on screen.
    send: [{path: [grep, kernel, tty], label: "write(1, …)", color: "#c2255c"}]
  - caption: With > count.txt, bash opened the file as fd 1 first. The same write now lands in the file.
    send: [{path: [grep, kernel, file], label: "write(1, …)", color: "#c2255c"}]
  - caption: With > /dev/null, fd 1 is the null device. The kernel accepts the bytes and throws them away.
    send: [{path: [grep, kernel, devnull], label: "write(1, …)", color: "#c2255c", drop: discarded}]
  - caption: With | sort, fd 1 is the write end of a pipe. sort reads the other end as its standard input.
    send: [{path: [grep, kernel, sort], label: "write(1, …)", color: "#c2255c"}]
```

```quiz
question: "Which of these can't you reach by opening a path?"
choices:
  - text: "The network interface eth1, to send packets on it"
    correct: true
    why: "Network interfaces have no /dev file. Programs use a socket, made with the socket system call, and name the interface."
  - text: "The kernel's view of process 1"
    why: "/proc/1/ is a directory of readable files the kernel fills in on demand."
  - text: "The device that discards everything"
    why: "That's /dev/null, a character device with a path like any file."
```

## The map: where things live

If every distribution put settings and logs wherever it liked, you would be lost on every new
server. Instead, every Linux system shares one tree starting at `/`, with every disk attached
somewhere inside it.

Programs and people agree where files go through the **Filesystem Hierarchy Standard (FHS)**,
version 3.0, kept by the Linux Foundation. Knowing the map means you can walk up to a server you
have never seen and find a service's settings and logs in seconds.

| Path | Holds | You'll look here for |
|---|---|---|
| `/etc` | this host's configuration, small text files | "how is this service set up?" |
| `/var` | data that changes as the system runs: `/var/log`, `/var/lib`, `/var/spool` | logs, a program's state, queues, a full disk |
| `/usr` | programs and their read-only files, shareable between machines | `/usr/bin`, `/usr/share/man`, `/usr/share/doc` |
| `/usr/local` | software installed by hand on this host, outside the package manager | a tool someone built here |
| `/opt` | add-on packages that bring their own folder | a vendor's application |
| `/home`, `/root` | users' own files; root's home is apart | your scripts and notes |
| `/srv` | data this server serves to others | a web site, a file share |
| `/tmp`, `/run` | temporary files; state since boot (process numbers, sockets) | lock files and Process Identifier (PID) files |
| `/dev`, `/proc`, `/sys` | device files and the kernel's live views, not on disk | devices, processes, hardware |
| `/boot` | the kernel and what the boot loader needs | (not in lab containers) |

The split to remember is **static against variable**. `/etc` and `/usr` change only when someone
changes the system. `/var` grows by itself, so it is where a full disk usually starts. On Debian,
`/bin` is a link to `/usr/bin`; `shell-files-tree` shows why.

```show
title: One service, spread across the tree
text: A small made-up service, tally, as the FHS would place it. Lab shell-files-tree uses it on srv1.
simplifies: tally is a teaching example; a packaged service would live in /usr/bin rather than /usr/local/bin. Its state and run-time files are illustrations of each folder's job.
stage:
  nodes:
    tally: {at: [280, 140], icon: "⚙", label: tally running}
    bin: {at: [60, 30], icon: "📦", label: /usr/local/bin}
    etc: {at: [500, 30], icon: "📝", label: /etc/tally}
    log: {at: [500, 250], icon: "📜", label: /var/log/tally}
    lib: {at: [60, 250], icon: "🗄", label: /var/lib/tally}
    run: {at: [280, 290], icon: "⏱", label: /run/tally}
  links: [bin-tally, tally-etc, tally-log, tally-lib, tally-run]
tables:
  "where tally's files are":
    columns: [kind, path, changes]
    rows: []
simulate:
  - caption: The program itself. It was installed by hand, so it lives in /usr/local/bin, read-only while it runs.
    send: [{from: bin, to: tally, label: "start", color: "#1c7ed6"}]
    tables: {"where tally's files are": {set: [[program, /usr/local/bin/tally, when upgraded]]}}
  - caption: Its settings. tally reads its configuration from /etc, where an administrator edits it.
    send: [{from: etc, to: tally, label: "read tally.conf", color: "#1c7ed6"}]
    tables: {"where tally's files are": {set: [[config, /etc/tally/tally.conf, when you edit it]]}}
  - caption: Its log grows all day under /var/log. This is the folder that fills a disk.
    send: [{from: tally, to: log, label: "append a line", color: "#e8590c"}]
    tables: {"where tally's files are": {set: [[log, /var/log/tally/tally.log, all the time]]}}
  - caption: Its saved state, kept between restarts, belongs in /var/lib.
    send: [{from: tally, to: lib, label: "save state", color: "#e8590c"}]
    tables: {"where tally's files are": {set: [[state, /var/lib/tally/, all the time]]}}
  - caption: Things that only make sense while the system is up, such as its process number, go in /run, which starts empty at every boot.
    send: [{from: tally, to: run, label: "write pid", color: "#e8590c"}]
    tables: {"where tally's files are": {set: [[run-time, /run/tally/, gone at reboot]]}}
```

```quiz
question: "A service misbehaves after someone changed it yesterday. Where do you look first, and second?"
choices:
  - text: "/etc for its configuration, then /var/log for what it says"
    correct: true
    why: "Settings live in /etc and logs under /var/log, on every distribution that follows the FHS."
  - text: "/usr/bin for its configuration, then /tmp for its logs"
    why: "/usr/bin holds programs, not settings; /tmp is for temporary files that can vanish."
  - text: "/proc for its configuration, then /home for its logs"
    why: "/proc is the kernel's live view, and /home is users' own files."
```

## Why servers are run from a shell

Servers have graphical tools, but administrators mostly type, for three plain reasons.

* **It works from anywhere.** A server is usually in a rack or a cloud far away, with no screen.
  `ssh` gives you a shell on it over the network, encrypted, on a slow link or from a phone. Module
  32 covers it in depth.
* **It can be written down and repeated.** A line you typed once can go into a script, a runbook, a
  ticket or a scheduled job and run the same way tomorrow, on a hundred machines. You can't paste a
  mouse click into a ticket.
* **It is the same on every box.** bash, the GNU tools and the file tree are on almost every Linux
  server, from a container like `srv1` to a router running Linux. Learn them once and they work
  everywhere, even on a machine so broken that nothing else starts.

```show
title: One command, many servers
text: An administrator checks the same thing on three servers from a laptop.
simplifies: Each ssh session is drawn as one arrow; logging in and the encryption are left out.
stage:
  nodes:
    admin: {at: [60, 140], icon: "💻", label: admin laptop}
    s1: {at: [400, 30], kind: server, label: web1}
    s2: {at: [400, 140], kind: server, label: web2}
    s3: {at: [400, 250], kind: server, label: db1}
  links: [admin-s1, admin-s2, admin-s3]
tables:
  "the same question everywhere":
    columns: [server, ran]
    rows: []
simulate:
  - caption: Over ssh, the administrator runs one line on web1 that counts errors in its log. The shell there expands and runs it exactly as on srv1.
    send: [{from: admin, to: s1, label: "ssh: grep -c …", color: "#1c7ed6"}, {from: s1, to: admin, label: "17", color: "#c2255c", at: 0.8}]
    tables: {"the same question everywhere": {set: [[web1, "grep -c error …"]]}}
  - caption: The same line, unchanged, on web2. No menus to find, no screens that differ between versions.
    send: [{from: admin, to: s2, label: "ssh: grep -c …", color: "#1c7ed6"}, {from: s2, to: admin, label: "0", color: "#c2255c", at: 0.8}]
    tables: {"the same question everywhere": {set: [[web2, "grep -c error …"]]}}
  - caption: And on db1. Put the three lines in a loop in a script and the check runs itself every night.
    send: [{from: admin, to: s3, label: "ssh: grep -c …", color: "#1c7ed6"}, {from: s3, to: admin, label: "2", color: "#c2255c", at: 0.8}]
    tables: {"the same question everywhere": {set: [[db1, "grep -c error …"]]}}
```

## This module's labs, and the certifications

Every lab runs on the same two hosts: `srv1` (192.168.1.10), the Debian 13 server you look after,
and `ws1` (192.168.1.20), a workstation on the same Local Area Network (LAN).

| Series | What you'll do |
|---|---|
| `shell-files` | read the tree on a live host and every field of `ls -l`; let bash expand names (globs, braces, quotes); see the inode under every name and make hard and symbolic links; find files by name, size, age and permissions |
| `shell-text` | send output where you want it (file descriptors, `>`, `2>&1`, pipes); search with regular expressions; cut, sort, count and rewrite text with `sort`, `uniq`, `sed` and `awk`; edit files in vim and nano |
| `shell-environment` | read man pages and other help; shell and environment variables and how `PATH` finds a command; the files a new shell reads at start; archives with `tar` and compression |
| `shell-troubleshooting` | tickets with hidden faults on `srv1`: a command that "isn't found", a file you can't open, output that goes missing, a disk that fills |

Three well-known certifications cover these skills. PYITE maps only the topics; it has no exam
content. The objectives were read on 15 December 2026.

| Certification | Objectives this module covers |
|---|---|
| Linux Professional Institute (LPI) LPIC-1, exams 101-500 and 102-500, objectives version 5.0 | 103.1 Work on the command line; 103.2 Process text streams using filters; 103.3 Perform basic file management; 103.4 Use streams, pipes and redirects; 103.7 Search text files using regular expressions; 103.8 Basic file editing; 104.6 Create and change hard and symbolic links; 104.7 Find system files and place files in the correct location; 105.1 Customize and use the shell environment (exam 102) |
| Red Hat Certified System Administrator (RHCSA), EX200, on RHEL 10 | "Understand and use essential tools": the shell prompt, input-output redirection, grep and regular expressions, tar with gzip and bzip2, creating and editing text files, managing files and directories, hard and soft links, and system documentation (man, info, `/usr/share/doc`). Its SSH, user-switching and permission items come in modules 26 and 32 |
| Linux Foundation Certified System Administrator (LFCS) | "Essential Commands" (20% of the exam). Its listed items (Git, services, performance, disk space, certificates) assume this module's shell skills; disk space comes up in `shell-troubleshooting`, the rest in later modules. The exam is "independent of distribution-specific tasks" |

| LPIC-1 objective | Where in this module |
|---|---|
| 103.1, 105.1 | `shell-environment-docs`, `shell-environment-variables`, `shell-environment-startup-files` |
| 103.2, 103.7 | `shell-text-filters`, `shell-text-regex` |
| 103.3 | `shell-files-expansion`, `shell-files-find`, `shell-environment-archives` |
| 103.4 | `shell-text-streams` |
| 103.8 | `shell-text-editing` |
| 104.6 | `shell-files-links` |
| 104.7 | `shell-files-tree`, `shell-files-find` |

After this module, `26-linux-users` (accounts, groups, and permissions) and `27-linux-systemd`
(processes, services, and systemd) build directly on it. Every later Linux module uses all three.

## Check your understanding

1. Someone says "Ubuntu and RHEL are different operating systems, so nothing you learn on one
   works on the other." What would you tell them?

   <details class="deeper"><summary>Answer</summary>

   Both run the Linux kernel with the same bash, GNU tools, systemd, and file tree. What differs is
   mostly packaging (`apt` and `.deb` against `dnf` and RPM) and release timing. Defaults also
   differ, such as the security module (AppArmor on Ubuntu, SELinux on RHEL), along with some
   package and file names.

   </details>

2. You type `cp *.conf /backup` in a folder with three `.conf` files. How many arguments does `cp`
   receive, and who found the files?

   <details class="deeper"><summary>Answer</summary>

   Four: the three file names and `/backup`. bash found the files during pathname expansion, before
   `cp` started; `cp` never saw the star.

   </details>

3. A variable `DIR` holds `/srv/old files`. Why does `ls $DIR` fail, and what fixes it?

   <details class="deeper"><summary>Answer</summary>

   Unquoted, the result of `$DIR` is word-split at the space, so `ls` gets `/srv/old` and `files`.
   `ls "$DIR"` keeps it one word, because word splitting skips results inside double quotes.

   </details>

4. Your terminal is running a long `ping` and you press Ctrl-C. Which part turns the key into a
   signal, and who receives it?

   <details class="deeper"><summary>Answer</summary>

   The kernel's terminal driver turns the interrupt character into `SIGINT` and sends it to the
   terminal's foreground process group, which is `ping`'s. bash is not in it, so it survives and
   prints a new prompt.

   </details>

5. A disk on a server keeps filling up. Which part of the tree do you look at first, and why?

   <details class="deeper"><summary>Answer</summary>

   `/var`, and `/var/log` in particular: it holds the data that grows while the system runs, while
   `/etc` and `/usr` only change when someone changes the system.

   </details>

## Where you'll see this

- `shell-first-steps-commands`, `shell-first-steps-files-and-pipes`, `basics-linux-scripting`: what you already did in 01-basics.
- `shell-files-tree`: the FHS on a live host, `ls -l` field by field, and the tally service across the tree.
- `shell-files-expansion`: globs, braces, tilde, variables and quotes, seen with `echo` and `set -x`.
- `shell-files-links`: the inode under every name, hard and symbolic links.
- `shell-files-find`: finding files by name, type, size, age and owner.
- `shell-text-streams`: file descriptors 0, 1 and 2, redirection, `/dev/null` and pipes.
- `shell-text-regex`, `shell-text-filters`, `shell-text-editing`: searching, filtering and editing text.
- `shell-environment-docs`, `shell-environment-variables`, `shell-environment-startup-files`, `shell-environment-archives`: help, `PATH`, startup files and archives.
- `shell-troubleshooting`: the module's troubleshooting lab, with faults to find yourself.
- `users-primer` (26-linux-users) and `systemd-primer` (27-linux-systemd): the next modules.

## Reference

- [Linux kernel documentation, admin-guide README](https://docs.kernel.org/admin-guide/README.html): "What is Linux?", the kernel as a Unix clone (kernel and userland).
- [syscalls(2)](https://man7.org/linux/man-pages/man2/syscalls.2.html): system calls as the interface between a program and the kernel (kernel and userland).
- [systemd(1)](https://man7.org/linux/man-pages/man1/systemd.1.html): systemd as system and service manager and process 1 (kernel and userland).
- [ls(1)](https://man7.org/linux/man-pages/man1/ls.1.html): `ls` is part of GNU coreutils (kernel and userland).
- [Debian FAQ, chapter 7, Basics of the Debian package management system](https://www.debian.org/doc/manuals/debian-faq/pkg-basics.en.html): `.deb` archives, `dpkg` and its front end `apt` (distributions).
- [Debian Releases](https://www.debian.org/releases/): stable, testing and unstable; Debian 13 *trixie*; the five-year life cycle with two years of LTS (distributions).
- [Debian FAQ, chapter 6, The Debian archives](https://www.debian.org/doc/manuals/debian-faq/ftparchives.en.html): how packages reach testing, the freeze, testing declared stable (distributions, "Going deeper").
- [Debian FAQ, chapter 3, Choosing a Debian distribution](https://www.debian.org/doc/manuals/debian-faq/choosing.en.html): "typically over 1 year between releases" (distributions).
- [Ubuntu release cycle](https://ubuntu.com/about/release-cycle): six-monthly releases, an LTS every two years with five years of standard security maintenance (distributions).
- [Ubuntu Server documentation, AppArmor](https://ubuntu.com/server/docs/how-to/security/apparmor/): AppArmor installed and loaded by default (distributions).
- [Red Hat Enterprise Linux life cycle](https://access.redhat.com/support/policy/updates/errata): the ten-year life cycle of RHEL 8, 9 and 10 (distributions).
- [Red Hat, What is CentOS Stream?](https://www.redhat.com/en/topics/linux/what-is-centos-stream): Fedora upstream of RHEL, RHEL developed in CentOS Stream, Stream becoming the next minor release (distributions).
- [DNF command reference](https://dnf.readthedocs.io/en/latest/command_ref.html): DNF, "a package manager for RPM-based Linux distributions" (distributions).
- [pty(7)](https://man7.org/linux/man-pages/man7/pty.7.html): the pseudoterminal pair and Ctrl-C becoming `SIGINT` for the foreground process group (terminal and shell).
- [termios(3)](https://man7.org/linux/man-pages/man3/termios.3.html): `VINTR`, Ctrl-C, "Send a SIGINT signal" (terminal and shell).
- [bash(1), GNU Bash 5.3](https://man7.org/linux/man-pages/man1/bash.1.html): JOB CONTROL (foreground process group and keyboard signals), SIGNALS (interactive bash catches `SIGINT`), DEFINITIONS (metacharacters), SIMPLE COMMAND EXPANSION (assignments and redirections saved, words expanded, redirections performed), EXPANSION (the order, process substitution, which expansions add words), Word Splitting, Pathname Expansion (unmatched patterns left unchanged, `nullglob`, `failglob`), Quote Removal, COMMAND EXECUTION (functions, builtins, `PATH` and the hash table) (how bash reads a line).
- [GNU Bash manual, §3.1.1 Shell Operation](https://www.gnu.org/software/bash/manual/html_node/Shell-Operation.html) and [§3.5 Shell Expansions](https://www.gnu.org/software/bash/manual/html_node/Shell-Expansions.html): the same steps and order in the reference manual (how bash reads a line).
- [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html): `/proc` as a pseudo-filesystem (everything is a file).
- [null(4)](https://man7.org/linux/man-pages/man4/null.4.html): writes to `/dev/null` discarded, reads return end of file (everything is a file).
- [pipe(2)](https://man7.org/linux/man-pages/man2/pipe.2.html): a pipe as a one-way channel with two file descriptors (everything is a file).
- [socket(2)](https://man7.org/linux/man-pages/man2/socket.2.html) and [netdevice(7)](https://man7.org/linux/man-pages/man7/netdevice.7.html): sockets return a file descriptor; network devices are configured by name through a socket (where it stops).
- [sys_class_net(5)](https://man7.org/linux/man-pages/man5/sys_class_net.5.html): `/sys/class/net` entries as links into `/sys/devices` (where it stops).
- [Filesystem Hierarchy Standard 3.0](https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html) and [hier(7)](https://man7.org/linux/man-pages/man7/hier.7.html): the purpose of `/etc`, `/var`, `/usr`, `/usr/local`, `/opt`, `/home`, `/root`, `/srv`, `/tmp`, `/run`, `/dev`, `/proc`, `/sys` and `/boot` (the map).
- [Debian wiki: UsrMerge](https://wiki.debian.org/UsrMerge): `/bin` as a link to `/usr/bin` (the map).
- [ssh(1)](https://man7.org/linux/man-pages/man1/ssh.1.html): logging in to and running commands on a remote machine over an encrypted connection (why a shell).
- [LPIC-1 objectives, version 5.0](https://www.lpi.org/our-certifications/exam-101-objectives/): objectives 103.1–103.4, 103.7, 103.8, 104.6, 104.7 and 105.1 and what each covers (certifications).
- [Red Hat EX200 RHCSA exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam): RHEL 10, "Understand and use essential tools", RPM packages and SELinux modes (certifications, distributions).
- [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the five domains and their weights, "Essential Commands", distribution independence (certifications).
