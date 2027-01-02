# The shell's jobs: background, foreground and hangups

## Introduction

**What it is, and the problem it solves.** When you type a command, the shell starts it and waits, and you get no prompt until it ends. Add `&` and the shell doesn't wait: the command runs in the background and the prompt comes straight back. **Job control** goes one step further and lets you change your mind after a command has started: freeze it, send it to the background, or bring it back to the keyboard.

All of this is tied to your terminal. When the terminal goes away, because you close the window, log out or lose the network connection, the programs you left behind usually end with it. Long work that has to outlive your login needs to be started differently, and this lab tries three ways.

**Where it came from.** Dennis Ritchie, one of the creators of Unix, wrote that once the system could create a new process for each command, programs detached with an ampersand became trivial to add. Most other systems, he noted, needed a special facility for submitting batch jobs ([Ritchie, "The Evolution of the Unix Time-sharing System"](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

Job control came from outside Bell Labs. Jim Kulp, then at the International Institute for Applied Systems Analysis (IIASA) in Austria, added job control to the C shell, a Unix shell from Berkeley, using features of the 4.1BSD (Berkeley Software Distribution) kernel ([Wikipedia, "Job control (Unix)"](https://en.wikipedia.org/wiki/Job_control_(Unix)); Joy, ["An Introduction to the C shell"](https://docs-archive.freebsd.org/44doc/usd/04.csh/paper.html), Acknowledgments). When the Portable Operating System Interface (POSIX) standard later specified the commands that run, bring back and list jobs, its developers based them on the KornShell versions rather than the C shell's ([POSIX.1-2017, fg, Rationale](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/fg.html)).

**Where this lab fits.** This is the third of four labs in the `systemd-processes` series. It builds on `systemd-processes-ps-signals`, where you stopped a program and sent it `SIGHUP`, and on `systemd-processes-priority`. The last way out, handing a program to systemd, leads on to the services series that starts with `systemd-units-services`. The next lab, `systemd-processes-proc-sysctl`, opens `/proc`.

## Before you start

- `systemd-processes-ps-signals`: process states (`T` stopped), `SIGHUP`, `SIGSTOP`, `SIGCONT`, `SigIgn` in `/proc/PID/status`.

This lab is the third of four on processes. "Lab 1" in the text is the one named above; you watched a stopped program there and read a signal mask.

## Scenario

Three chores are waiting on `srv1`:

- `pack-logs` archives the logs but takes half a minute, and you'd like your prompt back while it works.
- `mirror-sync` must keep copying the shared folder after you log out tonight.
- `watch-uploads` should run for good, whoever is logged in.

In this lab you learn what the shell does with the programs you start, and what happens to them when your terminal goes away. Then you try three ways to keep a program alive after you leave.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Use one terminal on `srv1` for the whole lab: jobs belong to the shell that started them, so a second terminal can't see the first one's jobs.

> **What's real here.** `srv1` is a container with its own systemd as process 1, and the shell, the jobs, the signals and systemd's services are all real. Two things are stand-ins. The three chores are short bash scripts the lab wrote into `/usr/local/bin` (`cat` shows each one). And you won't close a real terminal or drop a network connection. In Part 2 you start a throwaway shell and send it the hangup signal yourself, which is what the kernel would send it if its terminal closed.

## Concepts for this lab

### Foreground, background and jobs

When you type a command, bash starts it and waits. The command is in the **foreground**: it owns the terminal's keyboard, and you get no prompt until it ends. Put `&` at the end and bash starts it without waiting. It runs in the **background**, and the prompt comes straight back.

Each command line bash runs this way is a **job**, numbered from 1 for this shell:

- `jobs` lists them, and `jobs -l` adds each one's process identifier (PID);
- `%1` names job 1 wherever a PID would go, as in `kill %1`.

The numbers are private to one shell: another terminal has its own job 1.

Running something in the background sounds like a feature somebody had to design. In Unix it came almost free: the system already creates a new process for each command, so the shell simply doesn't wait for this one. The cost of that simplicity is the subject of this lab: a detached program still belongs to your shell and your terminal in several ways.

### Suspending and resuming

The ampersand has a gap: you must decide before you start. If you forget it, and the command turns out to take an hour, your only terminal is stuck. Your choices are to wait or to kill the work and begin again. **Job control** closes that gap by letting you change your mind afterwards.

Ctrl+Z doesn't end a foreground program. The terminal sends it `SIGTSTP`, "stop from the terminal", and it freezes in state `T`, just as `exporter` did with `SIGSTOP` in lab 1. bash then gives you the prompt. From there:

| Command | Does | Signal |
|---|---|---|
| `bg %1` | resume job 1 in the background | `SIGCONT` |
| `fg %1` | resume it in the foreground, owning the terminal again | `SIGCONT` |
| `kill %1` | end it | `SIGTERM` |

Without a number, `bg` and `fg` take the **current job**, marked `+` in `jobs`: the last one stopped or started. The one before it is marked `-`. This is bash's job control (Bash Reference Manual, "Job Control").

Two details follow from there being one keyboard and several programs:

- **Only one job may read the keyboard.** If several jobs read from the terminal at once, nobody could tell which one your typing was meant for. So the kernel's terminal driver stops a background job that tries to read from it ([GNU C Library manual, "Concepts of Job Control"](https://sourceware.org/glibc/manual/latest/html_node/Concepts-of-Job-Control.html)). A background job that stops by itself is very often one that is waiting to ask you a question. Bring it to the foreground and look.
- **The terminal's stop can be caught; the forced stop can't.** A program that has changed the terminal, for example by turning off the display of typed characters, needs a moment to put it right before it freezes. That's why Ctrl+Z sends a separate signal a program may handle first ([Job Control Signals](https://sourceware.org/glibc/manual/latest/html_node/Job-Control-Signals.html)).

### What a hangup does

A terminal is the original "line", as in a phone line. When it closes, the kernel sends `SIGHUP`, "hangup", to the shell that owns it. It closes when you shut the window, when the network drops your secure shell session, or when you log out.

bash's manual says what follows: before exiting, an interactive shell resends `SIGHUP` to all its jobs, running or stopped. Their default action for `SIGHUP` is to end. So everything you left in the background dies with the terminal. That is why "I started it with & and it was gone in the morning" is such a common story.

It looks unkind. The manuals don't state a reason, so this is the lesson's own reading: think of shared terminals. The next person sits down at the same terminal. The 1979 manual for Unix Version 7 tells you to start a protected command in the background, so that it doesn't react to that person's interrupts or steal their typing ([nice(1), Version 7](http://man.cat-v.org/unix_7th/1/nice)).

Cleaning up by default, and making survival something you ask for, keeps one user's leftovers out of the next user's way. The price is that long work dies with a dropped connection unless you planned for it.

There are three ways around it, each acting at a different point:

| Way | What it changes | After the hangup |
|---|---|---|
| `nohup command &` | the program ignores `SIGHUP` from its first instruction | bash sends `SIGHUP`, and the program throws it away |
| `disown %1` (or `disown -h %1`) | bash removes the job from its list (or marks it) | bash never sends it `SIGHUP` |
| `systemd-run command` | systemd starts it, outside your shell and terminal altogether | nothing reaches it; systemd looks after it |

`nohup` also points standard output at a file, `nohup.out`, if it would have gone to the terminal, since a closed terminal can't take output (nohup(1)). This lab tries `nohup` (Part 2) and `systemd-run` (Part 3).

## Part 1 — Ctrl+Z, bg and fg

### The idea

You started `pack-logs` and it will take 30 seconds. You don't want to end it, and you don't want to wait. Suspend it, send it to the background, keep working, and bring it back when you want to watch.

```show
title: "One job: foreground, stopped, background, foreground"
text: "Step through Task 1: pack-logs stopped with Ctrl+Z, sent to the background, and listed at each stage."
simplifies: "Output from this lab's run. pack-logs's progress lines and the ^Z echo are left out, and so are the last fg and the archive listing."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-processes-jobs, Task 1 on srv1 (this lab's run)"}
simulate:
  - caption: "pack-logs runs in the foreground: it owns the keyboard, and bash waits. Ctrl+Z makes the terminal send the stop-from-terminal signal (SIGTSTP). bash reports the job stopped and gives you the prompt."
    run:
      cmd: pack-logs
      out: "[1]+  Stopped                 pack-logs"
      hl: {"Stopped": warn}
  - caption: "jobs -l lists it with its process number (PID), 402. The + marks the current job: the one bg and fg take when you give no number."
    run:
      cmd: jobs -l
      out: "[1]+   402 Stopped                 pack-logs"
      hl: {"402": info}
  - caption: "ps shows the process itself frozen: state T, stopped. A stopped process runs no code, so its progress pauses."
    run:
      cmd: ps -o pid,stat,cmd -C pack-logs
      out: |
            PID STAT CMD
            402 T    /bin/bash /usr/local/bin/pack-logs
      hl: {"402 T": warn}
  - caption: "bg sends the continue signal (SIGCONT). bash echoes the job with a &: it now runs in the background, and the prompt stays yours."
    run:
      cmd: bg
      out: "[1]+ pack-logs &"
      hl: {"pack-logs &": ok}
  - caption: "jobs says Running. Later, fg hands it the keyboard again, and pack-logs finishes as if you had never stopped it."
    run:
      cmd: jobs
      out: "[1]+  Running                 pack-logs &"
      hl: {"Running": ok}
```

**Predict.** While `pack-logs` is stopped with Ctrl+Z, does it keep making progress?

**Task 1.** Run `pack-logs` and let it finish its archive, but don't sit and wait for it. Start it in the foreground, then press **Ctrl+Z** after the first progress line:

```bash on:srv1
pack-logs
```

Then, at the prompt:

```bash on:srv1
jobs -l
ps -o pid,stat,cmd -C pack-logs
bg
jobs
```

- `jobs -l` lists your jobs with their PIDs.
- `ps -o pid,stat,cmd -C pack-logs` shows the state letter of the process itself.
- `bg` resumes the current job in the background.
- `jobs` shows its new status.

Its progress lines keep appearing while you type. Before it finishes, bring it back with `fg` and let it end:

```bash on:srv1
fg
ls -l /var/backups/logs.tar.gz
```

`ls -l` shows the archive's size and time, proof that the job ran to the end.

### What happened

```text
[1]+  Stopped                 pack-logs
[1]+   402 Stopped                 pack-logs
    PID STAT CMD
    402 T    /bin/bash /usr/local/bin/pack-logs
[1]+ pack-logs &
[1]+  Running                 pack-logs &
```

Line by line:

1. bash's message after Ctrl+Z: job `[1]`, the current job (`+`), is `Stopped`.
2. `jobs -l`: the same job, now with its PID, 402.
3. `ps`: PID 402 is in state `T`, the same frozen state as `exporter` in lab 1.
4. `bg`: bash echoes the job with a `&`, showing it now runs as if you had typed it with one.
5. `jobs`: the job is `Running` in the background.

While it was stopped, its progress paused: a stopped process runs no code, so no new progress line can appear until it continues. After `bg` it ran again, in state `S` between its progress lines. `fg` handed it the keyboard, and the archive appeared when it ended.

One snag of background jobs: they still write to your terminal, which is why the progress lines interleave with what you type. Redirect output (`> file`) for anything chatty.

```quiz
question: "You press Ctrl+Z on a running pack-logs, then close the terminal without bg. What happens to pack-logs?"
choices:
  - text: "It ends: bash resends SIGHUP to its jobs, stopped ones too, and the job takes the default action"
    correct: true
    why: "Stopped jobs get the hangup like running ones; the shell also sends SIGCONT so a stopped job can act on it."
  - text: "It stays stopped forever, waiting for fg"
    why: "The shell that could resume it is gone, and it gets the hangup anyway."
  - text: "It finishes in the background on its own"
    why: "A stopped job never runs until something sends SIGCONT."
```

## Part 2 — Surviving the hangup: nohup

### The idea

`mirror-sync` must keep running after you log out. First watch a hangup kill a plain background job, in a throwaway shell, so you see the problem before fixing it.

The test:

1. `bash` starts a second shell inside your first, the throwaway one.
2. In it, start two long sleeps in the background: `sleep 1001` plainly, and `sleep 1002` under `nohup`.
3. `kill -HUP $$` sends that inner shell a hangup, as a closing terminal would. `$$` is the shell's own PID. The inner shell exits, and you are back in the outer shell.
4. Then look at the two sleeps and their parent process identifier (PPID).

```bash on:srv1
bash
sleep 1001 &
nohup sleep 1002 &
sleep 1
kill -HUP $$
```

```bash on:srv1
ps -o pid,ppid,stat,cmd -C sleep | grep -E 'PID|100[12]'
```

`ps -C sleep` lists every `sleep` on the server; `grep` keeps the header and the lines with 1001 or 1002.

```text
nohup: ignoring input and appending output to 'nohup.out'
Hangup
    PID    PPID STAT CMD
    506       1 S    sleep 1002
```

Read it top to bottom:

- `nohup` said it would put the program's output into `nohup.out`, because its output would have gone to the terminal.
- `Hangup` is the outer shell reporting how the inner shell ended: by `SIGHUP`.
- Only `sleep 1002` is left, and its parent is now PID 1. `sleep 1001` is gone.

```show
title: "A hangup reaches the shell, then its jobs"
text: "Step through the inner shell's hang-up and what each of its two jobs does with it."
simplifies: "Here you send the hang-up yourself with kill -HUP $$; in real life it comes when the terminal closes. ps printed only the survivor, so sleep 1001 has no PID here."
scene:
  type: ladder
  from: "systemd-processes-jobs, Part 2's throwaway shell and ps on srv1 (this lab's run)"
  parties: [{term: your terminal}, {inner: inner bash}, {s1: sleep 1001}, {s2: nohup sleep 1002}, {init: systemd (PID 1)}]
simulate:
  - caption: "In the inner shell you start two background jobs: sleep 1001 plainly, and sleep 1002 under nohup. nohup first sets the hang-up signal (SIGHUP) to ignored, and says: ignoring input and appending output to 'nohup.out'."
    send: [{from: inner, to: s1, label: "sleep 1001 &"}, {from: inner, to: s2, label: "nohup sleep 1002 &", at: 0.5}]
    mark: {s2: {text: ignores hang-up, tone: info}}
  - caption: "kill -HUP $$ sends the inner shell a hang-up, as a closing terminal would. $$ is the shell's own PID."
    send: [{from: term, to: inner, label: "hang-up: kill -HUP $$"}]
    mark: {inner: {text: got the hang-up, tone: warn}}
  - caption: "Before exiting, bash passes the hang-up on to every job. sleep 1001 takes the default action for it: it ends."
    send: [{from: inner, to: s1, label: "hang-up (SIGHUP)"}]
    mark: {s1: {text: ended, tone: bad}}
  - caption: "sleep 1002 gets the same signal, but it is set to ignored, so the kernel throws it away."
    send: [{from: inner, to: s2, label: "hang-up (SIGHUP)", drop: "ignored"}]
  - caption: "The inner shell exits, and the outer shell reports how it ended: Hangup."
    send: [{from: inner, to: term, label: "Hangup"}]
    mark: {inner: {text: ended, tone: muted}}
  - caption: "sleep 1002 has lost its parent, so the kernel makes process 1 its parent. ps shows 506, parent (PPID) 1, state S, sleep 1002, and no sleep 1001."
    mark: {s2: {text: "506, parent now 1", tone: ok}, init: {text: new parent, tone: info}}
```

**Predict.** How could you tell, without waiting for a hangup, that a running program will survive one?

**Task 2.** Start `mirror-sync` so that it survives a hangup, with its output in `/root/mirror-sync.log`, and prove it from `/proc`:

```bash on:srv1
cd /root
nohup mirror-sync > /root/mirror-sync.log 2>&1 &
sleep 1
grep SigIgn /proc/$(pgrep -x mirror-sync)/status
```

| Part | Meaning |
|---|---|
| `nohup mirror-sync` | start `mirror-sync` with `SIGHUP` ignored |
| `> /root/mirror-sync.log 2>&1` | its normal and error output go to that file, not the terminal |
| `&` | in the background |
| `grep SigIgn /proc/PID/status` | the mask of signals the process ignores, as in lab 1 |

### What happened

```text
SigIgn:	0000000000000005
```

Read the mask as in lab 1: 0x5 is 0x4 + 0x1, so bits 2 and 0 are on. That is signal 3, `SIGQUIT`, and signal 1, `SIGHUP`. Bit 0 is the proof: whatever sends `SIGHUP` later, the kernel throws it away, so `mirror-sync` will outlive this terminal.

A program inherits ignored signals across `exec` (signal(7)), and that is all `nohup` relies on. It sets `SIGHUP` to ignored, then replaces itself with your command. Because you redirected output yourself, `nohup` had nothing to say about `nohup.out` this time.

This explains the throwaway shell's test too. `sleep 1001` had no such bit, so the hangup ended it. The `nohup` one ignored it, lived on, and was adopted by PID 1 like every orphan.

```quiz
question: "SigIgn for a process reads 0000000000000004. Will it survive its terminal closing?"
choices:
  - text: "Not by itself: bit 0 (SIGHUP) is clear, so SIGHUP's default action, ending, still applies"
    correct: true
    why: "0x4 is only bit 2, SIGQUIT. Unless it catches SIGHUP or the shell never sends it (disown), it will end."
  - text: "Yes, because any ignored signal protects it"
    why: "Each bit stands for one signal; only bit 0 is SIGHUP."
  - text: "Yes, because it runs in the background"
    why: "bash sends SIGHUP to background jobs too."
```

## Part 3 — Hand it to systemd: systemd-run

### The idea

`nohup` keeps a program alive, but nobody looks after it. If it crashes, it stays dead. Its output goes to a file someone has to remember. And only `ps` knows it exists.

For a program that should simply run on the server, the better owner is the one that owns everything else: systemd. `systemd-run` asks systemd to start a command as a temporary unit, a **transient** service, outside your shell entirely (systemd-run(1)). A **unit** is systemd's name for one thing it manages, such as a service; the primer and series `systemd-units` cover units in depth.

What you gain is a program with a proper home. It runs in a clean, detached environment with systemd as its parent, and it appears in systemd's lists like any other service (systemd-run(1)).

What you give up is the convenience of your own shell. A clean environment means the variables you set in your terminal aren't there. If a script works when you type it and fails under systemd, check first for a setting or a folder that only your shell knew about.

```show
title: "nohup against systemd-run: who owns the program"
text: "Step through where each way puts the program in the process tree, and what knows about it."
simplifies: "The tree is cut to the processes this card names. mirror-sync's PID wasn't printed, so it has none here; its move to PID 1 is the adoption Part 2's ps showed."
scene:
  type: tree
  from: "systemd-processes-jobs, Parts 2 and 3: ps and systemctl status watch-uploads on srv1"
  nodes:
    - {id: init, label: "1 systemd"}
    - {id: orphan, parent: init, label: "mirror-sync (orphan)", hidden: true}
    - {id: unit, parent: init, label: watch-uploads.service, hidden: true}
    - {id: wu, parent: unit, label: "541 watch-uploads", hidden: true}
    - {id: sl, parent: wu, label: "547 sleep 15", hidden: true}
    - {id: shell, label: your shell}
    - {id: mirror, parent: shell, label: "mirror-sync (nohup)", hidden: true}
simulate:
  - caption: "nohup mirror-sync & makes mirror-sync a child of your shell that ignores the hang-up signal. Its output goes to the file you named."
    add: [mirror]
    mark: {mirror: {text: a job of this shell, tone: warn}}
  - caption: "When your shell goes, process 1 adopts mirror-sync, as it did sleep 1002 in Part 2. It is only an orphan: no unit, no name for systemd to manage, no restart."
    del: [mirror]
    add: [orphan]
    mark: {orphan: {text: "parent 1, no unit", tone: warn}}
  - caption: "systemd-run asks systemd to start the command. systemd itself starts watch-uploads.service: Main PID 541, with the sleep 15 it waits in. jobs printed nothing: it isn't your shell's job."
    add: [unit, wu, sl]
    mark: {unit: {text: "temporary unit", tone: ok}}
  - caption: "Its output goes to the journal: watch-uploads: new file scan1.pdf. It has a name, so systemctl can report on it, stop it and restart it."
    mark: {wu: {text: logs to the journal, tone: info}}
```

**Predict.** After `systemd-run`, what will `pgrep -x watch-uploads` and `jobs` each show?

**Task 3.** Have systemd run `watch-uploads` as the service `watch-uploads.service`, then give it something to notice:

```bash on:srv1
systemd-run --unit=watch-uploads /usr/local/bin/watch-uploads
jobs
systemctl status watch-uploads --no-pager
touch /srv/uploads/scan1.pdf
```

| Part | Meaning |
|---|---|
| `systemd-run --unit=watch-uploads` | ask systemd to run the command as a service named `watch-uploads.service` |
| `jobs` | check whether your shell counts it as one of its jobs |
| `systemctl status watch-uploads --no-pager` | the service's state, printed straight to the screen instead of a pager |
| `touch /srv/uploads/scan1.pdf` | create an empty file for `watch-uploads` to find |

`watch-uploads` looks for new files every 15 seconds. About 15 seconds later, read what it said (`journalctl -u` shows one unit's log lines):

```bash on:srv1
journalctl -u watch-uploads --no-pager | tail -3
```

### What happened

```text
Running as unit: watch-uploads.service; invocation ID: cd0a718294b04dc3b7f813995dd42187
● watch-uploads.service - [systemd-run] /usr/local/bin/watch-uploads
     Loaded: loaded (/run/systemd/transient/watch-uploads.service; transient)
  Transient: yes
     Active: active (running) since Tue 2026-12-15 16:35:53 UTC; 1s ago
   Main PID: 541 (watch-uploads)
     CGroup: /system.slice/watch-uploads.service
             ├─541 /bin/bash /usr/local/bin/watch-uploads
             └─547 sleep 15
Dec 15 16:36:08 srv1 watch-uploads[581]: watch-uploads: new file scan1.pdf
```

`systemd-run` answered with the unit's name. `jobs` printed nothing: the program isn't one of your shell's jobs, so no hangup of yours can reach it. `pgrep -x watch-uploads` would find it, though: it is the `Main PID` in the status.

The status, field by field:

- `Loaded`: systemd wrote a unit file for it under `/run/systemd/transient`, which lasts until the next boot. It is not enabled to start at boot; that needs a unit file of your own (series `systemd-units`).
- `Transient: yes`: a temporary unit, made by `systemd-run`.
- `Active`: running, since one second before you looked.
- `Main PID`: the program's own process.
- `CGroup`: the processes that belong to the service, here the script and the `sleep 15` it is waiting in. A **control group** (cgroup) is how systemd keeps track of every process a service starts.

The last line is from the journal, 15 seconds after the start: the service noticed `scan1.pdf`.

`systemctl stop watch-uploads` would end it properly. For anything meant to run unattended, this is the way to go; `nohup` and `disown` are for one evening's work.

```quiz
question: "Why does closing your terminal not affect watch-uploads at all?"
choices:
  - text: "systemd started it, so it was never a job of your shell and never got the shell's SIGHUP"
    correct: true
    why: "systemd-run only asked systemd to start it; the process is systemd's child, in its own unit."
  - text: "systemd-run ran it with nohup"
    why: "It doesn't need to: no hangup is ever sent to it, because no shell owns it."
  - text: "systemd blocks SIGHUP for every process"
    why: "systemd only sends signals to its units when asked; it doesn't change your shell's jobs."
```

## Summary

- A foreground program owns the keyboard until it ends. An ampersand starts a program in the background, and the prompt comes straight back.
- Each shell numbers its own jobs. Another terminal can't see them.
- Ctrl+Z suspends a foreground program. You stopped the log archive that way, sent it to the background and brought it back to finish.
- When a terminal closes, the shell gets a hangup and passes it to all its jobs, which end by default.
- You sent a throwaway shell a hangup. The plain background sleep ended, and the one under nohup lived on under process 1.
- nohup makes a program ignore the hangup from its first instruction. You proved it from the signal mask in /proc.
- You gave the upload watcher to systemd. It isn't one of your shell's jobs, so no hangup of yours can reach it.
- A program run by systemd starts in a clean environment, so settings that only your shell knew about are missing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Foreground | The program that owns the terminal's keyboard | Foreground, background and jobs |
| Background | A program that runs while the shell gives you the prompt back | Foreground, background and jobs |
| Job | A command line the shell started, numbered from 1 for that shell | Foreground, background and jobs |
| Job control | Suspending a job and resuming it in the foreground or background | Suspending and resuming |
| Current job | The job that bg and fg act on when you give no number | Suspending and resuming |
| Hangup (SIGHUP) | The signal sent when a terminal closes | What a hangup does |
| nohup | The command that starts a program with the hangup ignored | What a hangup does; Part 2 |
| disown | The shell command that takes a job off the shell's list | What a hangup does |
| Transient service | A temporary unit that systemd runs for one command | Part 3 |
| Control group (cgroup) | How systemd keeps track of every process a service starts | Part 3 |

## Verify

```console
labctl check systemd-processes-jobs
```

The **Checks** panel runs the same checks.

## Security lens

- A process that survives logout is exactly what an intruder wants: `nohup` jobs and orphans show up with PPID 1 and no unit. `ps -eo pid,ppid,user,cmd` and `systemd-cgls` (which lists every process under its unit) make the unowned ones stand out.
- `nohup.out` lands in the current directory, which may be world-readable: anything the job prints, secrets included, is in it. Redirect to a file you chose.
- `systemd-run` needs root, or a user's own systemd instance with `--user`, so an ordinary user can't make system services.
- Stopped jobs (`T`) keep their open files and locks; one left stopped can block others. `ps -eo stat,pid,cmd | grep '^T'` finds them.

## Further consideration

1. `nohup`, `disown`, `setsid`, `tmux` and `systemd-run` all keep a program alive after a hangup. Which would you pick for a one-off data copy you want to check on tomorrow, and which for something that must restart if it crashes?
2. Some secure shell server configurations end every process of a user at logout (systemd-logind's `KillUserProcesses=`). Which of this lab's three ways would still work then, and why?

## Reference

- [Bash Reference Manual, "Job Control Basics"](https://www.gnu.org/software/bash/manual/html_node/Job-Control-Basics.html) and ["Job Control Builtins"](https://www.gnu.org/software/bash/manual/html_node/Job-Control-Builtins.html): `&`, `jobs`, `%1`, `+` and `-`, `bg`, `fg`, `disown`, Ctrl+Z (Concepts, Part 1)
- [Bash Reference Manual, "Signals"](https://www.gnu.org/software/bash/manual/html_node/Signals.html): an interactive shell resends SIGHUP to all jobs, running or stopped, before exiting (Concepts, Part 2)
- [nohup(1)](https://man7.org/linux/man-pages/man1/nohup.1.html): ignoring hangups, `nohup.out` (Concepts, Part 2)
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): SIGHUP, SIGTSTP and SIGCONT, ignored dispositions kept across exec (Parts 1 and 2)
- [proc_pid_status(5)](https://man7.org/linux/man-pages/man5/proc_pid_status.5.html): the `SigIgn` mask (Part 2)
- [systemd-run(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html): transient service units, `--unit` (Part 3)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html) and [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `status`, `--no-pager`, `-u` (Part 3)
- [logind.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/logind.conf.html): `KillUserProcesses=` (Further consideration)
- [Ritchie, "The Evolution of the Unix Time-sharing System"](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html), AT&T Bell Laboratories Technical Journal 63, 1984: detached processes became trivial to add (Introduction)
- [Wikipedia, "Job control (Unix)"](https://en.wikipedia.org/wiki/Job_control_(Unix)): Jim Kulp, IIASA, the C shell and 4.1BSD (Introduction)
- Joy, ["An Introduction to the C shell"](https://docs-archive.freebsd.org/44doc/usd/04.csh/paper.html), Acknowledgments: Kulp added job control to the C shell (Introduction)
- [POSIX.1-2017, fg](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/fg.html), Rationale: the job commands are based on the KornShell (Introduction)
- GNU C Library manual, [Concepts of Job Control](https://sourceware.org/glibc/manual/latest/html_node/Concepts-of-Job-Control.html) and [Job Control Signals](https://sourceware.org/glibc/manual/latest/html_node/Job-Control-Signals.html): one job reads the terminal at a time, and why Ctrl+Z can be handled (Concepts)
- [nice(1), Unix Version 7 manual](http://man.cat-v.org/unix_7th/1/nice): the original description of protecting a command from hangups (Concepts)
