# Editing files with vim and nano

## Before you start

- `shell-text-filters`: `sed` substitution, addresses and ranges. vim's `:s` and `:d` are the same ideas.
- `shell-text-regex`: regular expressions, and why a dot needs a backslash.

## Scenario

The shop's database moved to a new server, `db1.example.net`. The shop itself is to listen on the standard web port, with more workers. All of it lives in one file, `/etc/shop/shop.conf`, on `srv1`.

Last lab you rewrote text with `sed` from the command line. This time you open the file and edit it yourself, in vim and in nano, the two editors you will find on almost every Linux server.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`.

> **What's real here.** vim, nano, `visudo` and the shell are the real programs on a Debian server, and every key in this lab works the same on one. The shop is not: no shop program runs on `srv1`, and nothing reads `/etc/shop/shop.conf`. The lab wrote the file when it started, so that you have a realistic configuration file to edit. That is why the file's own comment, "Restart the shop after a change", has nothing to restart here, and why `db1.example.net` needs to exist only as text (`example.net` is a name reserved for examples). On a real server, the edit is the same, and you would then restart the service and check that it came back.

## Concepts for this lab

### Why learn a terminal editor at all

A server has no desktop, and often no network route to your laptop's editor. When a service won't start at two in the morning, you are in a terminal on that server, and the fix is one line in a file in `/etc`.

`vi` is one of the utilities in the Portable Operating System Interface (POSIX) standard, so some `vi` is on nearly every Unix-like system. vim ("Vi IMproved") is the version Debian installs. nano is smaller and shows its keys on screen. Knowing both means you are never stuck.

### vim has modes

In most editors, pressing a letter key types that letter. vim usually doesn't. In its starting mode, each key is a **command**: `x` deletes a character, `j` moves down a line. That is the one idea to get past. Once you have it, vim is fast, because every command is a single key with no `Ctrl` or `Alt` to hold (vim documentation, "Vim modes").

Think of a mode as which hat vim is wearing. The same key means something different under each hat:

| Mode | You are in it when | Keys do | You get there with | You leave with |
|---|---|---|---|---|
| Normal | vim starts | move, delete, copy, change | `Esc` from any other mode | `i`, `:`, `/` |
| Insert | the bottom line says `-- INSERT --` | type text | `i` (before the cursor), `a` (after), `o` (new line below), `cw` (change a word) | `Esc` |
| Command-line | the cursor is on the bottom line after `:` or `/` | type an Ex command or a search | `:` or `/` in Normal mode | `Enter` runs it, `Esc` cancels |

An **Ex command** is a command typed after `:`, such as `:w` to write the file. They are named after `ex`, the line editor that `vi` is the screen mode of (POSIX).

When in doubt, press `Esc`, and you are in Normal mode. Your edits change a copy of the file in memory, the **buffer**. Nothing reaches the disk until you write it with `:w`.

### The commands you need

You don't need to learn these by heart: the tasks spell out every key. Come back to the tables when you want one.

| Keys (Normal mode) | Does |
|---|---|
| `h` `j` `k` `l` (or the arrow keys) | left, down, up, right |
| `w`, `b`, `0`, `$` | next word, previous word, start of line, end of line |
| `gg`, `G`, `18G` | first line, last line, line 18 |
| `/text`, `n`, `N` | search forward; next match; previous match |
| `x`, `dd`, `5dd` | delete a character; a line; five lines |
| `cw` | change from the cursor to the end of the word (deletes it, enters Insert mode) |
| `u`, `Ctrl+R`, `.` | undo; redo; repeat the last change |

| Command line | Does |
|---|---|
| `:w`, `:q`, `:wq` (or `ZZ` in Normal mode) | write; quit; write and quit |
| `:q!` | quit and throw away every change since the last write |
| `:%s/old/new/g` | replace `old` with `new` everywhere; `old` is a regex, as in `sed` |
| `:18,22d` | delete lines 18 to 22 |
| `:set number` | show line numbers |

Every command-line entry ends with `Enter`. Run `vimtutor` some day for a 30-minute guided lesson; it is installed on `srv1`.

## Part 1 — Modes: change a value and save

### The idea

The first two settings in the `[server]` section need new values: `listen_port` from 8080 to 80, and `workers` from 2 to 4.

In vim that takes four moves: find the line, switch to Insert mode just long enough to type, go back to Normal mode, write the file.

### See it

The first line below shows the two settings and their line numbers, so you know what to look for. `grep` searches for `listen_port` or `workers`: in a basic regex, `\|` means "or". `-n` adds line numbers.

The second line opens the file in vim. Look around with the arrow keys. Then leave without changing anything: press `Esc`, type `:q` and press `Enter`. Task 1 opens the file again.

```bash on:srv1
grep -n 'listen_port\|workers' /etc/shop/shop.conf
vim /etc/shop/shop.conf
```

```text
5:listen_port = 8080
6:workers = 2
```

The `grep` output says `listen_port` is on line 5 and `workers` on line 6. vim then fills the screen with the file (`grep`'s output comes back into view when vim exits). vim's bottom line says `"/etc/shop/shop.conf" 24L, 411B`: the file's name, 24 lines and 411 bytes. The cursor is on line 1, and you are in Normal mode.

```show
title: "vim's modes while changing one value"
text: "Step through the keys of Task 1's first change, one key at a time, and the mode each one leaves vim in."
simplifies: "Three of vim's modes are drawn (Visual and Replace are left out); typing 8, 0 is one column."
scene:
  type: lanes
  from: "shell-text-editing, vim 9.1 on pyite/linux (grep -n before and after, README)"
  lanes: [{normal: "moving (Normal)"}, {insert: "typing (Insert)"}, {cmdline: "bottom line (:)"}]
  slots: [{search: /listen_port}, {enter: Enter}, {dollar: "$"}, {b: b}, {cw: cw}, {type: 8 0}, {esc: Esc}, {wq: ":wq Enter"}]
simulate:
  - caption: "vim opens shop.conf in Normal mode: \"/etc/shop/shop.conf\" 24L, 411B. In Normal mode keys move the cursor and give commands. / opens the bottom line (Command-line mode) for a search."
    pins: {now: search}
    mark: {cmdline.search: {text: "/listen_port", tone: info}}
  - caption: "Enter runs the search and goes back to Normal mode, with the cursor on line 5: listen_port = 8080."
    pins: {now: enter}
    mark: {normal.enter: {text: "line 5", tone: info}}
  - caption: "$ moves to the end of the line, on the last 0; b moves back to the start of the word 8080. Both stay in Normal mode."
    pins: {now: b}
    mark: {normal.dollar: {text: "end of line", tone: muted}, normal.b: {text: "on 8080", tone: muted}}
  - caption: "cw (change word) deletes the word and switches to Insert mode, where keys type text. The bottom line says -- INSERT --."
    pins: {now: cw}
    mark: {insert.cw: {text: "-- INSERT --", tone: warn}}
  - caption: "Typing 8 and 0 inserts 80. The copy in vim's memory (the buffer) has changed; the file on disk still says 8080."
    pins: {now: type}
    mark: {insert.type: {text: "in memory: 80", tone: warn}}
  - caption: "Esc goes back to Normal mode."
    pins: {now: esc}
    mark: {normal.esc: {text: "Normal", tone: info}}
  - caption: ":wq writes the buffer to the file and quits. grep -n then prints 5:listen_port = 80: only the write reached the disk."
    pins: {now: wq}
    mark: {cmdline.wq: {text: "disk: 80", tone: ok}}
```

In the card, each row is a mode and each column a key: the marked cell is the mode that key leaves vim in.

**Predict.** You change 8080 to 80, then type `:q` instead of `:wq`. What does vim do?

**Task 1.** In vim, change `listen_port` to `80` and `workers` to `4` in `/etc/shop/shop.conf`, and save. One way, key by key:

1. `vim /etc/shop/shop.conf`
2. `/listen_port` and `Enter`, then `$` and `b` to reach `8080`, `cw`, type `80`, `Esc`.
3. `j` to go down to the `workers` line, `$` to reach `2`, `cw`, type `4`, `Esc`.
4. `:wq` and `Enter`.

What each key in step 2 does: `/listen_port` searches for the setting and puts the cursor on it. `$` jumps to the end of the line. `b` steps back to the start of the word, the `8` of `8080`. `cw` deletes `8080` and puts you in Insert mode, where you type the new value. `Esc` returns to Normal mode. Step 3 is the same on the next line.

Then check what reached the disk:

```bash on:srv1
grep -n 'listen_port\|workers' /etc/shop/shop.conf
```

### What happened

```text
5:listen_port = 80
6:workers = 4
```

Both lines on disk now carry the new values, so the write worked. Only `:wq` wrote the change.

Had you typed `:q` with an unsaved change, vim would have refused with `E37: No write since last change (add ! to override)`. `:q!` throws the changes away; `:wq` keeps them. That message is what most people meet the first time they can't get out of vim, and now you know both answers.

`cw` is two parts: a Normal-mode **operator** (`c`, change) and a **motion** (`w`, to the end of the word). The same grammar works with other parts: `dw` deletes a word, and `d$` deletes to the end of the line.

```quiz
question: "You open shop.conf, press x a few times by accident, and see characters vanish. How do you leave without harming the file?"
choices:
  - text: "Press Esc, then type :q! and Enter"
    correct: true
    why: "x is a Normal-mode delete in the buffer only; :q! quits and discards every change since the last write."
  - text: "Type :wq"
    why: "That would write the damaged buffer to the file."
  - text: "Close the terminal: vim saves nothing until you quit"
    why: "The file is safe, but vim leaves a swap file behind and warns about it next time; :q! is the clean way out."
```

## Part 2 — Search, replace and delete

### The idea

The old database server's name, `db-old.example.net`, appears three times in the file. Changing each one by hand is slow and easy to get wrong. vim's `:s` command does them all, with the same regex and flags as `sed`.

The `[legacy]` section is dead weight too: a header and three lines that are no longer used, plus the blank line after them. They should go.

### How :s and :d work

`:s` is Ex's substitute command, the ancestor of `sed`'s `s` (vim documentation, `:substitute`). Its full shape is `:RANGEs/PATTERN/REPLACEMENT/FLAGS`:

- The **range** in front says which lines. None means the current line, `%` means all lines, and `18,22` means lines 18 to 22.
- The **pattern** is a regex, as in `sed`.
- The **flags** come at the end. `g` means every match on a line, not just the first. `c` asks you to confirm each one: `y` yes, `n` no, `a` all, `q` quit.

The same ranges work with `d` (delete): `:18,22d` deletes lines 18 to 22. In Normal mode, a count before a command repeats it: `5dd` deletes five lines, starting at the cursor.

First, find every line that names the old server:

```bash on:srv1
grep -n 'db-old' /etc/shop/shop.conf
```

```text
10:host = db-old.example.net
15:host = db-old.example.net
20:import_host = db-old.example.net
```

Three lines, 10, 15 and 20: the database, the cache, and the `[legacy]` section's importer.

```show
title: ":%s and 5dd on the buffer"
text: "Step through replacing the old host everywhere, then deleting the [legacy] section with a count."
simplifies: "Only the lines that change are drawn; vim's undo history is mentioned in a caption, not shown."
stage:
  nodes:
    cmd: {at: [60, 130], icon: ":", label: "Command line"}
    buffer: {at: [300, 130], icon: "📄", label: "the buffer"}
    normal: {at: [540, 130], icon: "⌨", label: "Normal mode"}
  links:
    - cmd-buffer
    - buffer-normal
tables:
  "buffer lines":
    columns: [line, text]
    rows:
      - ["10", "host = db-old.example.net"]
      - ["15", "host = db-old.example.net"]
      - ["18", "[legacy]"]
      - ["19-21", "# kept for…, import_host = db-old…, import_user = importer"]
      - ["22", "(blank)"]
      - ["23", "[mail]"]
simulate:
  - caption: ":%s/db-old\\.example\\.net/db1.example.net/g runs on every line (%). The \\. is a real dot, as in grep."
    send: [{from: cmd, to: buffer, label: ":%s/…/…/g", color: "#1c7ed6"}]
    tables: {"buffer lines": {set: [["10", "host = db1.example.net"], ["15", "host = db1.example.net"], ["19-21", "# kept for…, import_host = db1…, import_user = importer"]]}}
  - caption: "vim reports 3 substitutions on 3 lines. One u in Normal mode would undo all three: one command, one change."
    ports: {cmd:buffer: {text: "3 on 3 lines", tone: ok}}
  - caption: "/\\[legacy and Enter puts the cursor on line 18. 5dd deletes that line and the four below it: the section and its blank line."
    send: [{from: normal, to: buffer, label: "5dd", color: "#c92a2a"}]
    ports: {cmd:buffer: null}
    tables: {"buffer lines": {del: ["18", "19-21", "22"], set: [["23", "[mail], now line 18"]]}}
```

In the card's table, the `line` column is each line's number in the buffer; `19-21` groups three lines into one row to save space.

**Predict.** If you typed `:%s/db-old.example.net/db1.example.net/g` without the backslashes, would the result be different for this file? For which kind of file could it be?

**Task 2.** In vim, replace every `db-old.example.net` in `/etc/shop/shop.conf` with `db1.example.net`, checking each one, and save:

1. `vim /etc/shop/shop.conf`
2. `:%s/db-old\.example\.net/db1.example.net/gc` and `Enter`; answer `y` for each match.
3. `:w` and `Enter` to write, and stay in vim for Task 3.

Read the command in step 2 piece by piece: `%` all lines; `s` substitute; `db-old\.example\.net` the old name, with `\.` for each real dot; `db1.example.net` the new name (a replacement is plain text, so its dots need no backslash); `g` every match on a line; `c` confirm each.

**Task 3.** Delete the `[legacy]` section, its four lines and the blank line after it, and save:

1. `:set number` to see line numbers.
2. `/\[legacy` and `Enter`, then `5dd`. (Or, on the command line, `:18,22d`.)
3. `:wq` and `Enter`.

In step 2, `/\[legacy` searches for the text `[legacy`. The `[` needs a backslash, because in a regex `[` starts a bracket expression. `5dd` then deletes five lines from the cursor: the header, the three lines under it, and the blank line.

Then show the file with a number in front of each line (`cat -n`):

```bash on:srv1
cat -n /etc/shop/shop.conf
```

### What happened

Without `c`, `:s` would have reported `3 substitutions on 3 lines`; with `c` you saw and approved each one.

The file has 19 lines now, five fewer than the 24 it started with. The `[mail]` section moved up from line 23 to line 18. The end of the `cat -n` output:

```text
    14	[cache]
    15	host = db1.example.net
    16	ttl = 300
    17	
    18	[mail]
    19	from = shop@example.net
```

Without the backslashes, `.` matches any character, so in this file the result is the same. In a file that also mentioned, say, `db-oldXexample-net`, that would have changed too.

If you had deleted the wrong lines, `u` would have brought them back. vim keeps an undo history for the whole session, so `u` works as many times as you have made changes.

```quiz
question: "The cursor is on line 18. What is the difference between 5dd and :18,22d?"
choices:
  - text: "None here: both delete lines 18 to 22"
    correct: true
    why: "5dd counts from the cursor; :18,22d names the lines. On line 18 they are the same five lines."
  - text: "5dd deletes five characters"
    why: "dd works on lines; 5x would delete five characters."
  - text: ":18,22d writes the file as well"
    why: "Ex commands change the buffer; only :w writes it."
```

```quiz
question: "Why does :%s/db-old/db1/ (without g) still change all three lines here?"
choices:
  - text: "% runs it on every line, and each line has only one match"
    correct: true
    why: "g is about several matches on one line; the range decides which lines."
  - text: "vim always replaces every match"
    why: "Without g, :s replaces the first match on each line in the range."
  - text: "It doesn't: it changes only the first line"
    why: "That is :s with no range, which works on the current line."
```

## Part 3 — nano, and choosing your editor with `EDITOR`

### The idea

nano has no modes. You type and the letters appear. Commands are `Ctrl` keys, and the two lines at the bottom of the screen always list them. nano is the editor Debian opens by default, and the easiest to use when you only need to add a line.

Some programs open an editor for you: `visudo` (which edits the file that controls `sudo`), `sudoedit`, `systemctl edit`, and bash's own `fc`. How do they know which editor you want? They look in the environment, the set of named values every program inherits from the shell that started it. Two **environment variables** name your editor: `VISUAL` and `EDITOR`.

Each program documents the order it checks them in:

- `sudoedit` tries `SUDO_EDITOR`, `VISUAL` and then `EDITOR` (sudo(8)).
- `systemctl edit` tries `SYSTEMD_EDITOR`, `EDITOR` and `VISUAL` (systemctl(1)).
- With none set, Debian Policy ("Editors and pagers") asks programs to fall back to `/usr/bin/editor`, which Debian points at nano. `sudo -V` on `srv1` shows `visudo` built that way, and `systemctl edit` tries `editor`, `nano`, `vim` and `vi` in turn.

### See it

nano's bottom lines on `srv1` (GNU nano 8.4), where `^` means `Ctrl`:

```text
^G Help   ^O Write Out  ^F Where Is  ^K Cut    ^T Execute  ^C Location
^X Exit   ^R Read File  ^\ Replace   ^U Paste  ^J Justify  ^/ Go To Line
```

So `^O Write Out` is `Ctrl+O`, which saves the file, and `^X Exit` is `Ctrl+X`, which leaves nano.

Which editor is the default, and what command does a program run? Two commands answer that:

- `readlink -f /usr/bin/editor` follows the link `/usr/bin/editor` (through every step, with `-f`) and prints the real program it ends at.
- `EDITOR=echo VISUAL= visudo` runs `visudo` with `EDITOR` set to `echo` and `VISUAL` set to nothing, for this one command only. `visudo` then "opens" its file with `echo`, which just prints the command line instead of opening an editor.

```bash on:srv1
readlink -f /usr/bin/editor
EDITOR=echo VISUAL= visudo
```

```text
/usr/bin/nano
-- /etc/sudoers.tmp
visudo: /etc/sudoers.tmp unchanged
```

Line 1: the default editor is nano. Line 2 is what `echo` printed, so `visudo` ran `echo -- /etc/sudoers.tmp`: it edits a temporary copy, not the real file. Line 3: the copy came back unchanged, so `visudo` left `/etc/sudoers` alone. When the copy has changed, `visudo` checks it before it replaces `/etc/sudoers`.

The form `VAR=value command` sets a variable for that one command only; your shell keeps its own value.

```show
title: "How a program picks your editor"
text: "Step through visudo choosing an editor with and without EDITOR set."
simplifies: "visudo really tries SUDO_EDITOR, VISUAL and EDITOR in that order before /usr/bin/editor; only EDITOR is drawn. Module 26 covers visudo and the sudoers file it checks."
stage:
  nodes:
    shell: {at: [60, 130], icon: "⌨", label: "bash"}
    visudo: {at: [280, 130], icon: "⚙", label: "visudo"}
    vim: {at: [500, 40], icon: "✎", label: "vim"}
    nano: {at: [500, 220], icon: "✎", label: "nano (editor)"}
  links:
    - shell-visudo
    - visudo-vim
    - visudo-nano
tables:
  "visudo's environment":
    columns: [variable, value]
    rows:
      - [EDITOR, "(not set)"]
simulate:
  - caption: "With no EDITOR in its environment, visudo uses its default, which on Debian leads to nano."
    send: [{from: shell, to: visudo, label: "visudo", color: "#1c7ed6"}, {from: visudo, to: nano, label: "sudoers.tmp", color: "#1c7ed6", at: 0.7}]
  - caption: "export EDITOR=vim in ~/.bashrc puts EDITOR into the environment of every shell that reads the file, and of each program it starts."
    tables: {"visudo's environment": {set: [[EDITOR, vim]]}}
  - caption: "Now visudo finds EDITOR=vim and opens the temporary copy in vim."
    send: [{from: shell, to: visudo, label: "visudo", color: "#1c7ed6"}, {from: visudo, to: vim, label: "sudoers.tmp", color: "#2b8a3e", at: 0.7}]
```

**Predict.** You add `export EDITOR=vim` to `~/.bashrc` and save. Will `echo $EDITOR` in the terminal you are already in print `vim`?

**Task 4.** Make vim the editor programs open for `root`. `/root/.bashrc` is a file of commands that bash runs each time it starts an interactive shell (one you type into). Edit it in nano and add one line at the end:

1. `nano /root/.bashrc`
2. Use the arrow keys to reach the end, then type `export EDITOR=vim` on a new line.
3. `Ctrl+O` and `Enter` to write it out, `Ctrl+X` to exit.

In step 3, `Ctrl+O` asks for the file name to write to, already filled in; `Enter` accepts it.

Then look at the result three ways:

- `tail -n 1` prints the file's last line, the one you added;
- `echo "now: $EDITOR"` prints this shell's value of `EDITOR`;
- `bash -ic '…'` starts a new bash that is interactive (`-i`), so it reads `~/.bashrc`, and runs one command (`-c`) in it.

```bash on:srv1
tail -n 1 /root/.bashrc
echo "now: $EDITOR"
bash -ic 'echo "new shell: $EDITOR"'
```

### What happened

```text
export EDITOR=vim
now: 
new shell: vim
```

The file changed, but your current shell read `~/.bashrc` when it started, so it still has no `EDITOR`: `now:` is followed by nothing. A new interactive shell reads the file and has it. `source ~/.bashrc` would load it into the current shell.

`export` is what makes the variable reach programs the shell starts. Without it, `EDITOR` would be a shell variable only, and `visudo` would never see it. Series `shell-environment` explains both: the difference between shell and environment variables, and which startup files each kind of shell reads.

In nano you never left "typing" mode. That is why nano's commands all need `Ctrl` (or `Alt`), and why vim's don't.

```quiz
question: "You put EDITOR=vim, without export, in ~/.bashrc. In a new shell, which editor does sudoedit open?"
choices:
  - text: "The default, nano: without export, EDITOR is not passed to programs the shell starts"
    correct: true
    why: "A shell variable stays in the shell; export puts it in the environment that child processes receive."
  - text: "vim: the line is in ~/.bashrc"
    why: "The shell sets the variable, but sudoedit only sees exported variables."
  - text: "None: sudoedit refuses to run"
    why: "sudoedit falls back to its default editor when no variable names one."
```

## Verify

```console
labctl check shell-text-editing
```

The **Checks** panel runs the same checks.

## Security lens

- An editor can run commands: vim's `:!` and nano's `^T` Execute start a shell. Anyone you let edit a file as root, with `sudo vim FILE`, can become root that way; `sudoedit FILE` runs the editor as yourself on a temporary copy instead.
- vim keeps a swap file next to the file (`.shop.conf.swp`) while you edit, holding your unsaved changes. After a crash, it is left in `/etc` with the file's contents; look for strays with `find /etc -name '.*.swp'`.
- `EDITOR` is trusted input: a program runs whatever it names. On a shared account, a changed `~/.bashrc` that sets `EDITOR` to a script runs that script the next time someone types `visudo`. `grep -n EDITOR ~/.bashrc ~/.profile` shows what is set.
- Edit configuration on a copy or keep one (`cp shop.conf shop.conf.bak`), and compare with `diff` before restarting a service.

## Further consideration

1. vim and `sed` share `:s`, regular expressions and line ranges. When would you rather script a change with `sed -i` or `vim -es` than open the file, for example across a hundred servers?
2. `visudo` checks the file before installing it, and `sudoedit` edits a copy. Which other files on a server would you want edited only through such a guard, and why?

## Reference

- [Vim documentation, intro.txt: Vim modes](https://vimhelp.org/intro.txt.html#vim-modes): Normal, Insert, Command-line modes and `Esc` (Concepts, Part 1)
- [Vim documentation, motion.txt](https://vimhelp.org/motion.txt.html), [insert.txt](https://vimhelp.org/insert.txt.html) and [change.txt](https://vimhelp.org/change.txt.html): `h j k l w b 0 $ gg G`, `i a o`, `x dd cw`, operators and motions, `:s` with ranges and the `g` and `c` flags, `:d` (Concepts, Parts 1 and 2)
- [Vim documentation, editing.txt](https://vimhelp.org/editing.txt.html), [undo.txt](https://vimhelp.org/undo.txt.html), [pattern.txt](https://vimhelp.org/pattern.txt.html) and [recover.txt](https://vimhelp.org/recover.txt.html): `:w :q :wq :q! ZZ`, `E37`, `u` and `Ctrl+R`, `/` and `n`, the swap file (Parts 1 and 2, Security lens)
- [POSIX, vi](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/vi.html) and [POSIX, ex](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ex.html): `vi` as a standard utility, and the `ex` editor whose commands vim's command line keeps (Concepts)
- [GNU nano manual](https://www.nano-editor.org/dist/latest/nano.html): the shortcut lines, Write Out, Exit, Execute (Part 3)
- [sudo(8)](https://manpages.debian.org/trixie/sudo/sudo.8.en.html) and [visudo(8)](https://manpages.debian.org/trixie/sudo/visudo.8.en.html): `sudoedit` and its editor variables, visudo's temporary copy and check (Part 3, Security lens)
- [systemctl(1)](https://man7.org/linux/man-pages/man1/systemctl.1.html): `systemctl edit` and `SYSTEMD_EDITOR`, `EDITOR`, `VISUAL` (Part 3)
- [GNU Bash manual, Bash Builtins (`fc`) and Bash Startup Files](https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html): `~/.bashrc` for interactive shells, `export`, `-i` and `-c` (Part 3)
- [Debian Policy §11.4, Editors and pagers](https://www.debian.org/doc/debian-policy/ch-customized-programs.html#editors-and-pagers): `EDITOR`, `VISUAL` and `/usr/bin/editor` (Part 3)
- [RFC 2606](https://www.rfc-editor.org/rfc/rfc2606): `example.net` reserved for examples (What's real here)
