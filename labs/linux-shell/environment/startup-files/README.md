# Startup files: login and interactive shells

## Introduction

**What it is, and the problem.** Every `export` you type vanishes when its terminal closes. A shell that should start with your settings has to read them from files, each time it starts, and which files bash reads depends on how it was started: as a login shell or not, and to type into or to run a script. Get that wrong and a setting works in one shell and is missing in the next. This lab measures which files each kind of shell reads on `srv1`, instead of memorizing a table. Then it gives one user her own shortcuts, aliases and functions, and gives every user the office's tools.

**Where it came from.** The module's primer, `shell-primer`, tells where bash came from. In brief, bash was created in 1989 by Brian Fox for the GNU Project (GNU stands for "GNU's Not Unix"), as a free software alternative to the Bourne shell; its name is short for "Bourne Again SHell" ([Wikipedia, "Bash"](https://en.wikipedia.org/wiki/Bash_%28Unix_shell%29), citing Computerworld). Its startup files carry some of that history, as Concepts shows.

**Where this lab fits.** This is lab 3 of four in the series `shell-environment`. It makes the variables and `PATH` of `shell-environment-variables` last, using `type` and `help` from `shell-environment-docs`. The last lab of the series is `shell-environment-archives`, and the module's `shell-troubleshooting` lab comes after the series.

## Before you start

- shell-environment-docs: type, and builtins.
- `shell-environment-variables`: shell variables against environment variables, `export`, `PATH`, and why a child process can't change its parent.

This is lab 3 of a series of four.

## Scenario

In the last lab every `export` vanished when its terminal closed. A shell that should start with settings has to read them from a file each time it starts. Which files it reads depends on how it was started. In this lab you measure that on `srv1` instead of memorizing a table. Then you give `alice` her own shortcuts, and give every user the office's tools.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`. The users `alice` and `bob` exist. Every output below was captured on this lab's `srv1`.

**What's real here.** `srv1` is a container: a walled-off part of the lab's virtual machine with its own files, users and programs, running a real Debian 13 system. Its `bash` and its startup files are Debian's own, so the files each shell reads are exactly those of a Debian server.

One thing differs: how your terminal starts. Nobody logs in to `srv1`. The lab opens your terminal with `docker exec -it … bash`, which starts a plain `bash` inside the container, so it is not a login shell (Concepts explains the term). On a real server you would log in over Secure Shell (SSH) and get a login shell. To see a real login in this lab you use `su -`, below.

## Concepts for this lab

### Becoming another user: su

To see what `alice`'s shells do, you start shells as her. `su alice` (substitute user) starts a shell as `alice`. You are `root`, so `su` doesn't ask for her password. `exit` ends that shell and brings you back to your own. With a dash, `su - alice` starts her shell as if she had just logged in, with a clean environment. `su - alice -c CMD` runs one command that way and returns.

"A clean environment" has a precise meaning. With the dash (the long form is --login), su as documented by the util-linux project clears every environment variable except a few that describe your terminal, such as TERM. It then sets `HOME`, `SHELL`, `USER`, `LOGNAME` and `PATH` for the new user, changes to her home folder, and starts her shell with a dash as the first character of its name, the sign that makes it a login shell ([su(1)](https://man7.org/linux/man-pages/man1/su.1.html)).

Without the dash, su leaves most of your environment in place, which Part 3 and the Security lens come back to.

In the paths below, `~` means the home folder of whoever the shell belongs to: for `alice`, `~/.bashrc` is `/home/alice/.bashrc`.

### Two questions about every shell

When bash starts, it asks itself two questions, and the answers pick its startup files (bash manual, "Bash Startup Files"):

- **Is it a login shell?** A login shell is the first shell of a session, the one that starts when someone logs in: at a console, over SSH, or with `su -`. Two signs give it away. Its name, which bash keeps in `$0`, starts with a dash (`-bash`). Or it was started with `--login` (`bash -l`). `shopt login_shell` answers too: `shopt` is the builtin that shows bash's options, and `login_shell` is one bash sets for itself.
- **Is it interactive?** An interactive shell reads commands from you at a prompt. A shell that runs a script or a `-c` command is not.

| How it starts | Login? | Interactive? | Example |
|---|---|---|---|
| log in at a console or over SSH, `su - alice`, `bash -l` | yes | yes | the first shell of a session |
| `bash` typed at a prompt, `su alice`, a new terminal window | no | yes | a shell inside a session |
| `su - alice -c CMD` | yes | no | one command with a login's settings |
| a script, `bash -c CMD` | no | no | reads no startup file at all |

The terminal this lab opens on `srv1` is started with `docker exec -it … bash`: interactive, not a login shell.

A shell can't see from the inside whether it is the first of a session, so it has to be told. The dash is that message, from the program that starts the session, such as the OpenSSH server or su with its dash. The bash manual defines a login shell exactly that way: argument zero starts with a dash, or the shell was given --login ([bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html), INVOCATION). The manuals don't say why a dash was chosen as the sign.

### Which files, for which kind

| Kind of shell | Reads, in order |
|---|---|
| login (interactive or not) | `/etc/profile`, then the first of `~/.bash_profile`, `~/.bash_login`, `~/.profile` that exists |
| interactive, not login | `/etc/bash.bashrc` (a Debian addition), then `~/.bashrc` |
| neither | none (only the file named in `BASH_ENV`, if that variable is set) |

The files in `/etc` are for every user; the files in `~` are each user's own.

The three names for the personal login file are history. bash was written as a free alternative to an older shell, the Bourne shell, known as sh ([Wikipedia, "Bash"](https://en.wikipedia.org/wiki/Bash_%28Unix_shell%29), citing Computerworld). When bash is started under the name sh, it tries to mimic the startup of historical versions of sh, and then a login shell reads only /etc/profile and the profile file in the home folder.

So the profile file is the old, shared name. As bash, it looks for its own bash_profile first and falls back to the shared name, and the effect is that a home folder set up for sh still works with bash ([bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html), INVOCATION).

One rule in that table causes real surprises: bash reads only the first of the three personal login files that exists and is readable (bash(1)).

Suppose alice creates a bash_profile file in her home to set one variable. From then on her login shells never read her profile file, and so never reach the lines that read her bashrc. Her aliases vanish from every login, and nothing prints an error. Part 1's markers would show it at once: the marker in the profile file would be missing.

Debian's own files then read each other, which is why you have to measure:

- `/etc/profile` reads `/etc/bash.bashrc` when the shell is interactive, and then every `*.sh` file in the folder `/etc/profile.d`.
- When `useradd` created `alice`, it copied a starter `~/.profile` from `/etc/skel` into her home. That `~/.profile` reads her `~/.bashrc` when the shell is bash.
- Debian's `~/.bashrc` starts by returning at once (stopping, without reading the rest) if the shell is not interactive.

The split has a purpose. Some things are **inherited**: exported variables such as `PATH` or `EDITOR` need setting once per session, at login, and every shell started later inherits them. Other things are **not inherited**: aliases, functions, the prompt and shell options. Those must be set again in every interactive shell, so they go in `~/.bashrc`.

What the split buys: a script behaves the same for every user, because it reads nothing personal. What it costs: two kinds of file to keep in step, and the chain of reads that Debian adds to make them meet, which Part 1 measures.

<details class="deeper"><summary>Going deeper: the rarer startup rules</summary>

The bash manual's INVOCATION section lists some cases the table leaves out ([bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html)):

- **A command over the network.** When bash finds its standard input connected to a network connection, as when the OpenSSH server runs a command for you, it reads /etc/bash.bashrc and the bashrc file even though it is not interactive. It skips this when started as sh, or with --norc.

- **Options that change the reading.** --noprofile skips /etc/profile and the personal login files, --norc skips the bashrc files, and --rcfile reads a file you name in place of the bashrc file.

- **Different real and effective user identifiers (IDs)**, as in a program that runs with someone else's rights. Unless given -p, bash then reads no startup file, imports no functions from the environment and resets its effective user ID to the real one.

- **The sh name.** Started as sh, an interactive shell that is not a login shell reads the file named by the `ENV` variable. The Portable Operating System Interface (POSIX) standard limits `ENV` to interactive shells, and tells the shell to ignore it when the real and effective user or group IDs differ ([POSIX, sh](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html)). The standard's rationale gives no reason for either rule.

</details>

## Part 1 — Measuring what each shell reads

### The idea

Tables like the ones above are easy to get wrong, and every distribution chains its files a little differently. A **marker** settles it: one `echo` line at the end of each file. Whatever markers a shell prints when it starts are the files it read, in the order it finished them.

### See it

First look at the two lines that make the files read each other. The first command shows lines 6 to 9 of `alice`'s `~/.bashrc` (`head` keeps the first 9, `tail` the last 4 of those). The second shows the part of her `~/.profile` that mentions `BASH_VERSION`, and the 4 lines after it (`-A4`):

```bash on:srv1
head -n 9 /home/alice/.bashrc | tail -n 4
grep -A4 'BASH_VERSION' /home/alice/.profile
```

```text
case $- in
    *i*) ;;
      *) return;;
esac
if [ -n "$BASH_VERSION" ]; then
    # include .bashrc if it exists
    if [ -f "$HOME/.bashrc" ]; then
	. "$HOME/.bashrc"
    fi
```

The first four lines are from `~/.bashrc`. `$-` holds the shell's current option letters, and `i` is there only in an interactive shell. In any other shell, `return` on line 8 stops reading `~/.bashrc` there. The last five lines are from `~/.profile`: if the shell is bash (`BASH_VERSION` is set) and `~/.bashrc` exists, it reads `~/.bashrc` with `.` (the same as `source`). That block sits near the top of `~/.profile`.

Now append a marker to the four files. `>>` adds a line at the end and leaves the file's owner as it was. The single quotes around each line keep the inner double quotes, so the file gets the line `echo "marker: …"` exactly:

```bash on:srv1
echo 'echo "marker: /etc/profile"' >> /etc/profile
echo 'echo "marker: /etc/bash.bashrc"' >> /etc/bash.bashrc
echo 'echo "marker: ~/.profile"' >> /home/alice/.profile
echo 'echo "marker: ~/.bashrc"' >> /home/alice/.bashrc
```

Start a login shell as `alice`, ask what it is, then leave. `su - alice` starts a new shell, so the lines meant for that shell are in a second block: run it once her prompt appears.

```bash on:srv1
su - alice
```

```bash on:srv1
shopt login_shell; echo $0
exit
```

```text
marker: /etc/bash.bashrc
marker: /etc/profile
marker: ~/.bashrc
marker: ~/.profile
login_shell    	on
-bash
```

Four markers printed as the shell started, before its prompt. Then `login_shell on` and the name `-bash`, with its dash: both say this is a login shell. The order of the markers looks odd at first. The card explains it:

```show
title: "What su - alice reads, and why the markers come in this order"
text: "Step through a login shell starting: each file runs other files before it reaches its own marker on its last line."
simplifies: "The two files from /etc/profile.d that Debian ships (bash completion and a systemd helper) and the checks inside each file are left out."
scene:
  - {type: terminal, host: "srv1", from: "shell-environment-startup-files, bash 5.2 on pyite/linux (README output)"}
  - type: lanes
    lanes: [{prof: /etc/profile}, {sysrc: /etc/bash.bashrc}, {uprof: ~/.profile}, {ubrc: ~/.bashrc}]
    slots: [{m1: 1st marker}, {m2: 2nd marker}, {m3: 3rd marker}, {m4: 4th marker}]
    items:
      - {id: profrun, lane: prof, at: m1, span: 2, text: "reading", hidden: true}
      - {id: sysrcm, lane: sysrc, at: m1, text: "read, marker", hidden: true}
      - {id: uprofrun, lane: uprof, at: m3, span: 2, text: "reading", hidden: true}
      - {id: ubrcm, lane: ubrc, at: m3, text: "read, marker", hidden: true}
simulate:
  - caption: "A login shell reads /etc/profile first. Near its top, because the shell is interactive, it reads /etc/bash.bashrc, whose marker on its last line prints first."
    run: {cmd: su - alice, out: "marker: /etc/bash.bashrc", hl: {"/etc/bash.bashrc": info}}
    pins: {now: m1}
    add: [profrun, sysrcm]
    mark: {sysrcm: ok}
  - caption: "/etc/profile goes on: it reads every *.sh file in /etc/profile.d, then reaches its own last line."
    run: {cmd: "", out: "marker: /etc/profile", hl: {"/etc/profile": info}}
    pins: {now: m2}
    mark: {profrun: {text: "done, marker", tone: ok}}
  - caption: "Next bash reads ~/.profile, because alice has no ~/.bash_profile or ~/.bash_login. Near its top, ~/.profile reads ~/.bashrc."
    run: {cmd: "", out: "marker: ~/.bashrc", hl: {"~/.bashrc": info}}
    pins: {now: m3}
    add: [uprofrun, ubrcm]
    mark: {ubrcm: ok}
  - caption: "Last, ~/.profile reaches its own marker, and the prompt appears. Each marker printed when its file finished: that is why a file read from inside another prints first."
    run: {cmd: "", out: "marker: ~/.profile", hl: {"~/.profile": info}}
    pins: {now: m4}
    mark: {uprofrun: {text: "done, marker", tone: ok}}
  - caption: "Asked in that shell, shopt says login_shell on, and the name in $0 starts with a dash: a login shell."
    run:
      cmd: shopt login_shell; echo $0
      out: |
        login_shell    	on
        -bash
      hl: {"-bash": ok}
    pins: {now: null}
```

**Predict.** Inside that login shell, `alice` types `bash` to start another shell. Which of the four markers will it print?

**Task 1.** Measure it: log in as `alice`, start `bash` inside, look at the markers, and leave both shells. Write the name of `alice`'s own file that the inner `bash` read into `/root/answers/nonlogin-file`. Then try the other two kinds of shell, and remove the markers.

The first two commands each start a new shell, so the steps are in separate blocks: run each when the prompt before it has appeared.

1. `su - alice` starts her login shell; `bash` starts a second shell inside it.
2. `shopt login_shell; echo $0` asks the inner shell what it is.
3. The two `exit`s leave the inner shell, then the login shell, and you are `root` again.
4. `su - alice -c true` and `bash -c true` start the other two kinds. `true` is a command that does nothing, so you see only the markers.
5. `sed -i '/^echo "marker: /d' FILES` deletes, in place (`-i`), every line that starts with `echo "marker: ` in the four files.

```bash on:srv1
su - alice
```

```bash on:srv1
bash
```

```bash on:srv1
shopt login_shell; echo $0
exit
exit
```

Back in root's shell:

```bash on:srv1
su - alice -c true
bash -c true
sed -i '/^echo "marker: /d' /etc/profile /etc/bash.bashrc /home/alice/.profile /home/alice/.bashrc
```

Type your answer line yourself, your answer in place of `FILE`: `echo FILE > /root/answers/nonlogin-file`

### What happened

The inner `bash` printed:

```text
marker: /etc/bash.bashrc
marker: ~/.bashrc
login_shell    	off
bash
```

The inner `bash` is interactive but not a login shell: `login_shell off`, and its name has no dash. So it read only `/etc/bash.bashrc` and `~/.bashrc`, and the answer is `.bashrc`. It didn't need `/etc/profile`: it inherited `PATH` and every other exported variable from the login shell around it.

The other two kinds printed these lines, both from `su - alice -c true`:

```text
marker: /etc/profile
marker: ~/.profile
```

`su - alice -c true` is a login shell that isn't interactive. So `/etc/profile` skipped `/etc/bash.bashrc`, and `~/.bashrc` returned at line 8, before its marker on the last line. `bash -c true` printed nothing at all, which is why a script never sees your aliases.

An SSH login works the same way as `su -`: when no command is given, OpenSSH starts the shell with a dash in front of its name, so it is a login shell.

Given a command to run, as in a remote command over SSH, the shell is not interactive: it runs that one command and exits. The bash manual says that bash, finding its standard input connected to a network connection, then reads /etc/bash.bashrc and the bashrc file anyway (Concepts, "Going deeper"). That is a second reason the guard on line 8 of alice's bashrc matters: it stops a remote command from running her interactive settings.

```quiz
question: "You put export EDITOR=nano in alice's ~/.bashrc only. Does a script that alice runs from her prompt see EDITOR?"
choices:
  - text: "Yes: her interactive shell read ~/.bashrc and exported EDITOR, and the script inherits it"
    correct: true
    why: "The script reads no startup file, but it inherits the environment of the shell that started it."
  - text: "No: scripts never read ~/.bashrc"
    why: "True that it doesn't read the file, but exported variables arrive through the environment, not through files."
  - text: "Only if the script starts with #!/bin/bash"
    why: "The interpreter doesn't matter: every process inherits its parent's environment."
```

```quiz
question: "Which shell reads /etc/profile?"
choices:
  - text: "su - bob, interactive or not"
    correct: true
    why: "su - makes a login shell, and every login shell reads /etc/profile."
  - text: "bash typed at bob's prompt"
    why: "That is an interactive non-login shell: /etc/bash.bashrc and ~/.bashrc only."
  - text: "Every bash, including scripts"
    why: "A script's shell is neither login nor interactive and reads no startup file."
```

<details class="deeper"><summary>Going deeper: where this su came from</summary>

**su.** The manual page records that the su from the util-linux project was derived from the coreutils su, which was based on an implementation by David MacKenzie, and was later refactored by Karel Zak ([su(1)](https://man7.org/linux/man-pages/man1/su.1.html)).

</details>

## Part 2 — One user's shortcuts: aliases and functions

### The idea

`alice` types `ls -l` all day, and often makes a folder and goes straight into it. Two features of bash save her typing:

- An **alias** replaces a word at the start of a command with some text before the line runs. `alias ll='ls -l'` makes `ll /srv` run `ls -l /srv`. It can only add words at the front.
- A **function** is a small named group of commands that runs inside the current shell. Its arguments arrive in `$1`, `$2` and so on. Example: `mkcd() { mkdir -p "$1" && cd "$1"; }` makes the folder named by its first argument, and if that works (`&&`), moves into it. Because a function runs in this shell, its `cd` moves your prompt. A script could never do that, because it runs as a child process (lab `shell-environment-variables`).

Neither is inherited by child processes. So both belong in `~/.bashrc`, which every interactive shell reads, and login shells too, through `~/.profile`.

Which to choose? The bash manual is blunt: for almost every purpose, aliases are superseded by shell functions. It also says aliases are not expanded at all when the shell is not interactive, unless the expand_aliases option is set ([bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html), ALIASES). An alias buys brevity: one line, and it can only paste text in front of what you type. A function costs a few more characters but can take arguments, test results and change the shell's own state, as mkcd does.

**Predict.** After you add both lines to `alice`'s `~/.bashrc`, will `su - alice -c 'type ll'` find the alias?

**Task 2.** Give `alice` the alias `ll` for `ls -l` and the function `mkcd`, by adding them to the end of her `~/.bashrc`. Then try them in a new shell of hers.

The first four lines are one command, safe to paste together. `cat >> FILE <<'EOF'` takes the lines that follow, up to the line `EOF`, and appends them to the file (a *here document*). The quotes around `'EOF'` stop your shell from expanding `$1` while it writes the file, so the file gets `$1` itself.

`su - alice` starts her shell, so the four lines for that shell, up to `exit`, are in their own block. The last block runs from your own `root` shell again.

```bash on:srv1
cat >> /home/alice/.bashrc <<'EOF'
alias ll='ls -l'
mkcd() { mkdir -p "$1" && cd "$1"; }
EOF
su - alice
```

```bash on:srv1
type ll mkcd
mkcd projects/2027
pwd
exit
```

```bash on:srv1
su - alice -c 'type ll'
```

### What happened

```text
ll is aliased to `ls -l'
mkcd is a function
mkcd () 
{ 
    mkdir -p "$1" && cd "$1"
}
/home/alice/projects/2027
-bash: line 1: type: ll: not found
```

Reading down: `type` showed both definitions, the alias and the function's body. `pwd` printed `/home/alice/projects/2027`, so `mkcd` made the folder and moved the prompt into it. The last line is from `su - alice -c 'type ll'`, and it didn't find `ll`. `su - alice -c` is not interactive, so her `~/.bashrc` returned at line 8, before the alias.

That is the design working. Commands run without a person, from cron (the scheduler) or a script, shouldn't depend on one person's shortcuts. A shell that's already running doesn't see new lines either; `source ~/.bashrc` reads them into it.

```show
title: "Where a definition in ~/.bashrc reaches"
text: "Step through alice's shells after Task 2: which ones read her ~/.bashrc, and which find ll and mkcd."
simplifies: "ps's list is cut to alice's shells (her systemd --user processes are left out), bash's job-control warnings are left out, and so is mkcd's printed body. Errors are shown with the command that printed them."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-environment-startup-files on srv1 after Task 2, bash 5.2.37 (run Dec 21)"}
  - type: tree
    nodes:
      - {id: login, label: "302 -bash (login, -c)", hidden: true}
      - {id: inner, parent: login, label: "305 bash -i", hidden: true}
      - {id: ps, parent: inner, label: "308 ps --forest", hidden: true}
      - {id: suc, label: "su - alice -c 'type ll'", hidden: true}
      - {id: bc, label: "bash -c (a command)", hidden: true}
      - {id: scr, label: "bash /tmp/t.sh (script)", hidden: true}
simulate:
  - caption: "Task 2 added both definitions at the end of alice's ~/.bashrc."
    run:
      cmd: tail -2 /home/alice/.bashrc
      out: |
        alias ll='ls -l'
        mkcd() { mkdir -p "$1" && cd "$1"; }
      hl: {"alias ll='ls -l'": info}
  - caption: "An interactive bash (-i) reads ~/.bashrc itself. ps --forest draws it, 305, as a child of alice's login shell, 302. It has both: it read its own copy, because aliases and functions are never passed to children."
    run:
      cmd: "su - alice -c 'bash -ic \"ps -o pid,ppid,args --forest; type ll mkcd\"'"
      out: |2
            PID    PPID COMMAND
            302     272 -bash -c bash -ic "ps -o pid,ppid,args --forest; type ll mkcd" 2>&1
            305     302  \_ bash -ic ps -o pid,ppid,args --forest; type ll mkcd
            308     305      \_ ps -o pid,ppid,args --forest
        ll is aliased to `ls -l'
        mkcd is a function
      hl: {"ll is aliased to": ok, "mkcd is a function": ok}
    add: [login, inner, ps]
    mark: {inner: {text: "has ll and mkcd", tone: ok}}
  - caption: "su - alice -c starts a login shell that is not interactive. ~/.profile still reads ~/.bashrc, but its first lines return early for a shell no person types into, so ll is never defined."
    run:
      cmd: "su - alice -c 'type ll'"
      out: "-bash: line 1: type: ll: not found"
      hl: {"ll: not found": bad}
    add: [suc]
    mark: {suc: {text: "not interactive: no ll", tone: bad}}
  - caption: "A plain bash -c reads no startup file at all, so neither name exists."
    run:
      cmd: "su - alice -c \"bash -c 'type ll mkcd'\""
      out: |
        bash: line 1: type: ll: not found
        bash: line 1: type: mkcd: not found
      hl: {"mkcd: not found": bad}
    add: [bc]
    mark: {bc: {text: "reads nothing: neither", tone: bad}}
  - caption: "A script is the same: a non-interactive bash. That is the design: a script, or a job cron runs, must spell out ls -l and never depend on one person's shortcuts."
    run:
      cmd: "printf '#!/bin/bash\\ntype ll\\n' > /tmp/t.sh; su - alice -c 'bash /tmp/t.sh'"
      out: "/tmp/t.sh: line 2: type: ll: not found"
      hl: {"ll: not found": bad}
    add: [scr]
    mark: {scr: {text: "a script: no ll", tone: bad}}
```

```quiz
question: "Why is mkcd a function and not a script in /usr/local/bin?"
choices:
  - text: "A script runs as a child process, so its cd would change only the child's directory"
    correct: true
    why: "Functions run inside the current shell; a child can never change its parent's directory."
  - text: "Scripts can't take arguments like $1"
    why: "They can; the problem is the process boundary, not the arguments."
  - text: "Only functions may call mkdir"
    why: "Any command may call mkdir."
```

## Part 3 — Everyone's login: /etc/profile.d

### The idea

The office's tools are in `/opt/office/bin`, which is not on anyone's `PATH`. Try the tool as `root`, and print the `PATH` that `bob` gets at login:

```bash on:srv1
officetool
su - bob -c 'echo $PATH'
```

```text
bash: officetool: command not found
/usr/local/bin:/usr/bin:/bin:/usr/local/games:/usr/games
```

Neither `PATH` has `/opt/office/bin`, so neither shell finds the tool.

You could edit `/etc/profile`, but then your lines are mixed in with the distribution's, and the next person has to read the whole file to find them. There is a better place. `/etc/profile` reads every file in `/etc/profile.d` whose name ends in `.sh`, in name order. A file you drop in there (a *drop-in*) is yours alone: easy to find, to review and to remove. `PATH` is inherited, so setting it once at login reaches every program of the session.

The cost of that reach is the other side of the same coin. A drop-in is code that runs at the start of every login shell, for every user, root included. A typing mistake in it prints its error at every login on the server, and a mistake in `PATH` can leave every user's shell unable to find ordinary commands. Test a drop-in with a login shell, as Task 3 does, before you log out of the shell you are using.

<details class="deeper"><summary>Going deeper: which names /etc/profile.d accepts</summary>

`/etc/profile` doesn't simply take every `*.sh` file. It asks the program `run-parts` for the list, with its `--list` and `--regex` options, so a file there must also match `run-parts`'s name rules to be read. A plain name such as `office.sh` passes. The rules are in run-parts(8), and the exact pattern is in the loop near the end of `/etc/profile` on `srv1`.

</details>

```show
title: "One drop-in file reaches every user's login"
text: "Step through bob logging in after /etc/profile.d/office.sh is added."
simplifies: "Debian's two other files in /etc/profile.d are left out; they run before office.sh because their names sort first."
stage:
  nodes:
    login: {at: [40, 130], icon: "⌨", label: "su - bob"}
    profile: {at: [260, 130], icon: "📄", label: "/etc/profile"}
    dropin: {at: [480, 40], icon: "📄", label: "profile.d/office.sh"}
    tool: {at: [480, 230], icon: "⚙", label: "officetool"}
  links:
    - login-profile
    - profile-dropin
    - login-tool
tables:
  "bob's PATH":
    columns: [after reading, PATH ends with]
    rows: []
simulate:
  - caption: "bob's login shell reads /etc/profile, which sets the PATH for ordinary users."
    send: [{from: login, to: profile, label: "login: read", color: "#1c7ed6"}]
    tables: {"bob's PATH": {set: [["/etc/profile", "…:/usr/local/games:/usr/games"]]}}
  - caption: "At its end /etc/profile loops over /etc/profile.d/*.sh and sources office.sh, which appends /opt/office/bin."
    send: [{from: profile, to: dropin, label: ". office.sh", color: "#1c7ed6"}]
    tables: {"bob's PATH": {set: [["office.sh", "…:/usr/games:/opt/office/bin"]]}}
  - caption: "Now the word officetool is found in the last PATH directory, and every program bob starts inherits that PATH."
    send: [{from: login, to: tool, label: "officetool", color: "#2b8a3e"}]
```

**Predict.** After you add the file, will `officetool` work in the terminal you already have open? In `su bob`, without the dash?

**Task 3.** Create `/etc/profile.d/office.sh` that appends `/opt/office/bin` to `PATH`, then test it with a login shell and with the other kinds. The first four lines write the file with a here document, as in Task 2. Then each test line runs one command and returns, so the whole block is safe to paste:

- `su - bob -c 'echo $PATH'` prints the `PATH` of a login shell of `bob`'s;
- `su - bob -c officetool` runs the tool in a login shell;
- `su bob -c officetool` runs it in a shell of `bob`'s that is not a login shell;
- `officetool` runs it in your own terminal.

```bash on:srv1
cat > /etc/profile.d/office.sh <<'EOF'
# office.sh: the office's own tools, for every user's login shell
PATH="$PATH:/opt/office/bin"
EOF
su - bob -c 'echo $PATH'
su - bob -c officetool
su bob -c officetool
officetool
```

### What happened

```text
/usr/local/bin:/usr/bin:/bin:/usr/local/games:/usr/games:/opt/office/bin
officetool: hello bob
bash: line 1: officetool: command not found
bash: officetool: command not found
```

One line per test, in order:

1. The login shell's `PATH` now ends in `/opt/office/bin`: it read the new file.
2. So the login shell found the tool, which greets `bob` by name.
3. `su bob` is not a login shell, so it read no `/etc/profile`. It kept the environment of your root shell, `PATH` included (on this server `su` resets `PATH` only with `-`).
4. Your own terminal started before the file existed, and isn't a login shell anyway. `bash -l` or `source /etc/profile.d/office.sh` brings the setting in.

The file needs no `export`: `/etc/profile` already exported `PATH`, and a variable stays exported when it changes.

Appending puts the new directory last, so it can't shadow a system command (lab `shell-environment-variables`). The file is read by `sh` as well as `bash`, since `/etc/profile` is shared by both. So keep it to plain POSIX (Portable Operating System Interface) shell, the standard that every `sh` follows, with no bash-only features.

```quiz
question: "A new user, carol, is created tomorrow with useradd -m. Will her login shells find officetool?"
choices:
  - text: "Yes: every login shell reads /etc/profile, which reads /etc/profile.d/office.sh"
    correct: true
    why: "The file is system-wide; nothing needs to be copied into carol's home."
  - text: "Only if office.sh is copied into /etc/skel"
    why: "/etc/skel is copied into new homes, but the system-wide file is read from /etc for everyone."
  - text: "No: only users who existed when the file was made"
    why: "Startup files are read each time a shell starts, not once per user."
```

## Summary

- Two questions decide which startup files bash reads: is it a login shell, and is it interactive?
- A login shell reads the system-wide profile and then the first personal login file that exists. An interactive shell that is not a login shell reads the two bashrc files. A script reads none.
- You measured this with markers. Debian's files also read each other, so a file that is read from inside another prints its marker first.
- Exported variables are inherited, so setting them once at login is enough. Aliases and functions are not, so they belong in the personal bashrc file, which every interactive shell reads.
- You gave one user an alias and a function. A function runs in the current shell, so it can change the directory you are in, which a script can't.
- You gave every user a new directory on the search path with one small file in /etc/profile.d. It reaches login shells only.
- Startup files are code that runs at each login. /etc/profile.d reaches every user, root included, so keep these files writable only by their owner and root.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Login shell | The first shell of a session, marked by a dash in front of its name or by an option | Two questions about every shell |
| Interactive shell | A shell that reads commands from a person at a prompt | Two questions about every shell |
| Startup file | A file of commands that a shell reads each time it starts | Which files, for which kind |
| Personal login file | The first of three files in a user's home that a login shell finds and reads | Which files, for which kind |
| Inherited | Passed from a shell to the programs and shells it starts, as exported variables are | Which files, for which kind |
| Marker | A line added to a file that prints a message when the file is read | Part 1 |
| Alias | A word that bash replaces with other text at the start of a command | Part 2 |
| Function | A small named group of commands that runs inside the current shell | Part 2 |
| Drop-in | A separate small file that adds to a system's settings without editing the main file | Part 3 |

## Verify

```console
labctl check shell-environment-startup-files
```

The **Checks** panel runs the same checks.

## Security lens

- Startup files run code every time someone logs in. An attacker who can write `~/.bashrc` can define `sudo` as a function that records the password, and `/etc/profile.d` reaches every user, root included. Keep both writable only by their owner and root.
- Notice it: `ls -l /etc/profile.d ~/.bashrc ~/.profile`, `type sudo` (it should say a file, not a function), and `grep -n 'alias\|()' ~/.bashrc` for definitions you didn't write.
- `su alice` without the dash keeps root's environment, `PATH` included, so a directory you added to root's `PATH` follows you into `alice`'s shell. Use `su -` for a clean start.
- Don't put secrets in startup files: they are plain text in the home directory, and every program inherits an exported variable.
- bash itself guards against one case. When its real and effective user identifiers differ, which happens when a program runs with someone else's rights, bash reads no startup file and imports no functions from the environment unless given -p ([bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html), INVOCATION). The manual doesn't say why; the effect is that a user can't slip their own startup code into a shell running with more rights.

## Further consideration

1. `/etc/profile.d/office.sh` changes `PATH` only for login shells of `sh` and `bash`. What would you check for a user whose login shell is something else, such as `zsh`?
2. A service started by systemd reads none of these files. Where would you give a service its environment variables instead?
3. alice creates a bash_profile file in her home that sets one variable. Which of Part 1's markers would her next login with su and the dash stop printing, and which one line in the new file would bring her aliases back?

## Reference

- [GNU Bash manual, "Bash Startup Files"](https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html): login and interactive shells, `~/.bash_profile`, `~/.bash_login`, `~/.profile`, `~/.bashrc`, `BASH_ENV`, the case run by sshd (Concepts, Part 1)
- [GNU Bash manual, "What is an Interactive Shell?"](https://www.gnu.org/software/bash/manual/html_node/What-is-an-Interactive-Shell_003f.html): `$-` containing `i` (Part 1)
- [GNU Bash manual, "Aliases"](https://www.gnu.org/software/bash/manual/html_node/Aliases.html) and ["Shell Functions"](https://www.gnu.org/software/bash/manual/html_node/Shell-Functions.html): aliases replace the first word and aren't expanded in non-interactive shells; functions run in the current shell (Part 2)
- [GNU Bash manual, "Redirections"](https://www.gnu.org/software/bash/manual/html_node/Redirections.html): here documents, and a quoted delimiter that stops expansion (Part 2)
- [GNU Bash manual, "The Shopt Builtin"](https://www.gnu.org/software/bash/manual/html_node/The-Shopt-Builtin.html): `login_shell` (Part 1)
- `man bash` on `srv1`, section INVOCATION and FILES: Debian's `/etc/bash.bashrc`, read by interactive shells (Concepts)
- [su(1)](https://man7.org/linux/man-pages/man1/su.1.html): what `-` (`--login`) resets, and the `-` in front of the shell's name (Concepts, Parts 1 and 3); also the variables it keeps and sets, and its history from the coreutils su by David MacKenzie, refactored by Karel Zak (Part 1 Going deeper)
- [bash(1), Debian trixie](https://manpages.debian.org/trixie/bash/bash.1.en.html), INVOCATION and ALIASES: the definition of a login shell, the first readable personal login file, the sh mode that mimics historical sh, the network-connection case, --noprofile, --norc and --rcfile, the rule for different real and effective user identifiers, and aliases superseded by functions (Concepts, Parts 1 and 2, Security lens)
- [The Open Group Base Specifications Issue 8, "sh"](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html): `ENV` read only by interactive shells, and ignored when the real and effective user or group identifiers differ (Concepts fold)
- [Wikipedia, "Bash (Unix shell)"](https://en.wikipedia.org/wiki/Bash_%28Unix_shell%29), citing Computerworld: bash created in 1989 by Brian Fox for the GNU Project, as a free alternative to the Bourne shell (Concepts, Introduction)
- [OpenSSH `session.c`](https://github.com/openssh/openssh-portable/blob/master/session.c): with no command, the shell is started with a dash in front of its name, as a login shell (Part 1)
- [run-parts(8)](https://manpages.debian.org/trixie/debianutils/run-parts.8.en.html): the `--list` and `--regex` options `/etc/profile` uses on `/etc/profile.d` (Part 3)
