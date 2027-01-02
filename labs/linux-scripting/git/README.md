# Keeping scripts in Git

## Introduction

**What Git is, and the problem it solves.** A folder of scripts changes over time, and sooner or later someone asks what changed last week, who changed it, and whether the old version still exists. Keeping dated copies by hand doesn't answer that well. Git is a version control system: it records the state of a folder at moments you choose, with a note saying who made each change and why, so you can compare versions and go back.

**What people did before Git.** The dated-copy habit has a long history, and its faults are familiar: it is easy to forget which folder you are in, and write over the wrong file. Tools came along to keep the versions for you, first on one computer, and then on a central server that a whole team could share.

The central server had a weakness of its own. While it was down, nobody could save a version, and if its disk was lost without a backup, so was the history. Git belongs to a later kind, called distributed: every clone holds the full history, so every clone is also a complete copy to restore from ([Pro Git §1.1](https://git-scm.com/book/en/v2/Getting-Started-About-Version-Control)).

**Why Git was written.** From 2002 the Linux kernel project used BitKeeper, a commercial tool it could use free of charge. In 2005 the two sides fell out and the free use ended. Linus Torvalds, who had created Linux, and the community around it then built a tool of their own.

The goals were speed, a simple design, support for thousands of parallel branches, full distribution, and the ability to handle a project as large as the kernel ([Pro Git §1.2](https://git-scm.com/book/en/v2/Getting-Started-A-Short-History-of-Git)). The first commit was made on 7 April 2005, using Git itself ([GitHub, "Git turns 20"](https://github.blog/open-source/git/git-turns-20-a-qa-with-linus-torvalds/)). A folder of four scripts needs almost none of that.

**Where this lab fits.** This is the module's first lesson on Git. The primer `bash-primer` and the `bash-scripts` series (`bash-scripts-conditions` to `bash-scripts-automation`) built the scripts; this lab keeps them in Git. It follows the reading `bash-reading-python`, and the reading `bash-reading-git-history` goes further with tags, the stash, conflicts, rebase and undo.

## Before you start

- `basics-linux-scripting`: a first script file, run as `./name`.
- `shell-text-streams`: `>` into a file and reading a command's output.

You don't need any Git. You should be able to read a long file listing (owner and permissions), and know that Secure Shell (SSH) lets you log in to another machine over an encrypted connection; the lab sets up the SSH keys for you.

## Scenario

The admin of `srv1` keeps a handful of small scripts in `/root/adminscripts`. They work, mostly. But nobody can say what changed last week or who changed it, and the only copy lives on the server. In this lab you put the folder under Git, record and compare changes, and try a new script on a branch. Then you share the repository with your workstation `ws1` over the Secure Shell (SSH), and push a fix back from there.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server; holds the scripts and the shared repository | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | the admin's workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1` from the topology; you are `root`. Part 4 uses `ws1` too. The image's Git is version 2.47.3 (`git --version`), and every output below comes from it.

**What's real here.** Everything you run is the real thing: Git 2.47.3, OpenSSH, and a real clone and push between two machines. `srv1` and `ws1` are containers on the lab's virtual machine (VM), joined by one lab link; to Git and SSH they are two separate computers. PYITE runs without internet access, so the remote repository in Part 4 is local too: a bare repository on `srv1` at `192.168.1.10`, reached across the lab LAN.

Nothing goes to an Internet hosting service; Pro Git §4.4 sets up a shared repository on your own server the same way.

One step is done for you. At start-up, `ws1` made its own key pair, and the lab copied the public half into the account `git` on `srv1`. On a real network you would do that yourself; module 32-linux-security shows how. `srv1` also makes new SSH host keys every time the lab starts, so the fingerprint you see in Part 4 will differ from the one printed here.

## Concepts for this lab

### What Git keeps, and where

Picture saving a copy of a folder every time you finish a change, with a note saying who changed it and why. Git does that for you, without wasting space. It is a version control system: it records the state of a folder at moments you choose. You can then see what changed, when, by whom and why, and go back.

Each recorded state is a **commit**. Git records a **snapshot** of every file each time, not a list of edits. A file that didn't change is not stored again: the new snapshot points at the copy Git already has (Pro Git §1.3).

Git is *distributed*: every clone holds the full history, so every clone is also a complete copy to restore from ([Pro Git §1.1](https://git-scm.com/book/en/v2/Getting-Started-About-Version-Control)). It was written for the Linux kernel, with speed, a simple design and thousands of parallel branches among its goals ([Pro Git §1.2](https://git-scm.com/book/en/v2/Getting-Started-A-Short-History-of-Git)). You benefit even with a folder of four scripts: the same design makes everything in this lab instant, and lets it work with no network.

**Why whole snapshots.** Many older systems kept one version of a file and a list of changes to it. To show you an old version, they had to work through the changes. Git goes straight to the snapshot. Whole copies sound wasteful, and an early report on Git said so, while noting that disk space was considered cheap ([LWN, "The guts of git"](https://lwn.net/Articles/131657/)).

Git later packs similar versions together and stores only the differences between them, so you get simple snapshots to think about and compact files on disk ([Pro Git §10.4](https://git-scm.com/book/en/v2/Git-Internals-Packfiles)).

A Git folder has three places, and most of Git's commands move content between them:

| Place | What it is | On disk |
|---|---|---|
| **working tree** | the files you see and edit | `/root/adminscripts/*` |
| **staging area** (the **index**) | the next commit, as you are assembling it | `.git/index` |
| **repository** | every commit ever made, and the branches that point at them | `.git/objects`, `.git/refs` |

Think of the staging area as a box you pack before posting it. `git add` copies a file's current content into the box (the index). `git commit` seals the whole box into one commit. Committing in two steps lets you choose exactly which changes go together.

**What the extra step costs.** It is one more thing to forget. Everyone who uses Git has, at some point, fixed a file, committed, and found the fix missing, because the box was packed before the last edit. Part 2 creates that situation on purpose, so that you can recognize it from the status output.

A file goes through four states on the way:

| State | Means |
|---|---|
| **untracked** | Git sees the file but has never stored it; every file starts here until you first add it |
| **modified** | changed in the working tree since it was last staged or committed |
| **staged** | that change copied into the index, ready for the next commit |
| **committed** | stored in the repository |

### Git's three kinds of object

Git stores everything in `.git/objects`. Each thing it stores is an **object**, and each object is named by a **hash** of its own content. A hash works like a fingerprint: Git computes it from the content, and different content gives a different name. By default Git uses a 40-digit hexadecimal Secure Hash Algorithm 1 (SHA-1) checksum (Pro Git §1.3, §10.2).

**Why name things by their content.** If a name is worked out from the content, then damage gives itself away: a file whose bytes have changed no longer matches its own name. That was the point. Linus Torvalds, who began Git, has said the hashes were "never about the security"; they were about finding corruption, which he had already met with an earlier tool ([GitHub, "Git turns 20"](https://github.blog/open-source/git/git-turns-20-a-qa-with-linus-torvalds/)). You also get tidiness for free, since two identical files can only ever have one name, and are stored once.

There are three kinds of object that you make in this lab (a fourth, the annotated tag, is in the fold below):

- a **blob** holds one file's content, and nothing else: no name, no permissions;
- a **tree** is one directory: a list of names, each with its mode and the blob or tree it points at;
- a **commit** points at one tree (the snapshot), at its **parent** commit (the one before it), and carries the author, the time and the message.

Because the name is a hash of the content, the same content always gets the same name, on any machine. A **branch** is just a file holding one commit's name. `HEAD` says which branch you are on (Pro Git §3.1).

**Why one commit vouches for everything before it.** A commit's content includes its parent's name, and the parent's includes the name before that. Change one letter in an old commit and its name changes, so the next commit no longer points at it, and so on up to the present.

The README file in Git's very first commit puts the result this way: once you have the name of one commit, no earlier step can be faked ([Git, first README](https://raw.githubusercontent.com/git/git/e83c5163316f89bfbde7d9ab23ca2e25604af290/README)). It also states the limit. Git tells you that the content is intact. Whether you should trust the person who wrote it is a question for signatures.

<details class="deeper"><summary>Going deeper: a fourth object, and what happened to SHA-1</summary>

**The fourth kind.** Blobs, trees and commits are the three you make in this lab. There is one more: an annotated tag, a label for a release that carries its author, a date and a message, is stored as a full object too ([Pro Git §2.6](https://git-scm.com/book/en/v2/Git-Basics-Tagging)). The reading lesson on Git history covers it.

**The hash itself.** On 23 February 2017, researchers showed two different files with the same SHA-1 checksum, a collision. Git has used a hardened version of SHA-1 since release 2.13.0, which that attack does not defeat. The project still considers SHA-1 weak, and it has designed a move to a stronger hash ([Git, hash function transition](https://git-scm.com/docs/hash-function-transition)). The change is slow for a reason you can now see: every name in every repository is a hash, and each one is written inside other objects.

</details>

## Part 1 — A repository and its first commit

### The idea

A folder of scripts with no history is a folder you are afraid to change. Making it a repository costs one command. From then on, every change you commit can be read back and undone. The first commit is also where you decide what does **not** belong in the history, such as output files the scripts write.

### See it

Go to the folder, list it, and read the log file in it:

```bash on:srv1
cd /root/adminscripts
ls -l
cat disk-report.log
```

```text
total 12
-rwxr-xr-x 1 root root 138 Dec 15 17:07 backup-home
-rwxr-xr-x 1 root root 249 Dec 15 17:07 disk-report
-rw-r--r-- 1 root root  70 Dec 15 17:07 disk-report.log
no file system is 90% full or more
no file system is 90% full or more
```

There are two scripts (the `x` in `-rwxr-xr-x` marks them executable), and a log that `disk-report` wrote each time it ran. It ran twice, so the log has two lines.

Now make the folder a repository and ask Git what it sees:

```bash on:srv1
git init -b main
git status
```

| Command | What it does |
|---|---|
| `git init` | makes the current folder a repository, by creating the hidden `.git` folder |
| `-b main` | names the first branch `main`. Without it, this Git version still calls it `master` and prints a hint that the default is "subject to change". |
| `git status` | says which branch you are on and the state of each file |

```text
Initialized empty Git repository in /root/adminscripts/.git/
On branch main

No commits yet

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	backup-home
	disk-report
	disk-report.log

nothing added to commit but untracked files present (use "git add" to track)
```

`git init` made only the hidden `.git` folder; your files are untouched. `git status` reads top to bottom: you are on branch `main`, there are no commits yet, and all three files are **untracked**, so Git doesn't store any of them yet.

Git also refuses to commit until it knows who you are. On `srv1` a commit without an identity stops with `Author identity unknown` and `fatal: unable to auto-detect email address (got 'root@srv1.(none)')`.

**Why Git insists.** Pro Git says every commit uses this information, and that it is immutably baked into the commits you create ([Pro Git §1.6](https://git-scm.com/book/en/v2/Getting-Started-First-Time-Git-Setup)). Because a commit's own name is worked out from its content, this lesson's reading is that a wrong name can't be corrected later without making a new commit. A shared log in which half the changes were made by "root" answers "what" and "when", but not "who", and "who" is usually the first thing you want to ask.

**Task 1.** Make `/root/adminscripts` a repository on branch `main` (the commands above), then tell Git your name and email. Use your own name if you like:

```bash on:srv1
git config --global user.name "Office Admin"
git config --global user.email admin@example.net
git config --global --list
```

| Part | Means |
|---|---|
| `git config` | reads or sets one Git setting |
| `--global` | for this user: writes to `~/.gitconfig`, so every repository of this user gets it |
| `user.name "Office Admin"` | the name recorded in each commit you make |
| `user.email admin@example.net` | the email recorded with it |
| `--list` | prints every setting in that file |

```text
user.name=Office Admin
user.email=admin@example.net
```

Both settings are stored, one `name=value` per line.

**Predict.** If you ran `git add .` now, would `disk-report.log` go into the first commit? Do you want it there?

```show
title: "git add fills the staging area, git commit records it"
text: "Step through the first commit of /root/adminscripts. The terminal shows what each command printed; the table shows where each file's content is: only in the folder (working tree), staged (index), or stored in a commit (HEAD)."
simplifies: "Only the commands and lines of the README run that matter here; the index really holds each file's blob name, mode and timestamps, and a commit also writes a tree and moves the branch. git add and printf print nothing when they work."
scene:
  - {type: terminal, host: "root@srv1: /root/adminscripts", prompt: "#", from: "bash-git, git 2.47.3 on srv1 (README run, Tasks 1-2)"}
  - type: table
tables:
  "where each file is":
    columns: [file, working tree, index, HEAD]
    rows:
      - [backup-home, "yes", "-", "-"]
      - [disk-report, "yes", "-", "-"]
      - [disk-report.log, "yes", "-", "-"]
simulate:
  - caption: "After git init, every file is untracked: Git sees it in the folder but has never stored it. There are no commits yet."
    run:
      cmd: git init -b main && git status
      out: |
        Initialized empty Git repository in /root/adminscripts/.git/
        On branch main

        No commits yet

        Untracked files:
          (use "git add <file>..." to include in what will be committed)
        	backup-home
        	disk-report
        	disk-report.log
      hl: {"No commits yet": info, "Untracked files:": warn}
    mark: {"where each file is": {backup-home: {working tree: warn}, disk-report: {working tree: warn}, disk-report.log: {working tree: warn}}}
  - caption: "A .gitignore holding the pattern *.log tells Git to leave the log out: git status stops listing it, and git add . skips it. The .gitignore file itself is new, so it is untracked too."
    run:
      cmd: "printf '*.log\\n' > .gitignore"
      out: ""
    tables: {"where each file is": {set: [[".gitignore", "yes", "-", "-"], [disk-report.log, "ignored", "-", "-"]]}}
    mark: {"where each file is": {disk-report.log: muted}}
  - caption: "git add . copies the current content of every file that isn't ignored into the staging area (the index). It prints nothing. git status now lists the three under Changes to be committed."
    run:
      cmd: git add .
      out: ""
    tables: {"where each file is": {set: [[".gitignore", "yes", staged, "-"], [backup-home, "yes", staged, "-"], [disk-report, "yes", staged, "-"]]}}
    mark: {"where each file is": {".gitignore": {index: ok}, backup-home: {index: ok}, disk-report: {index: ok}}}
  - caption: "git commit stores what is in the index as one commit, the first on main (root-commit). Folder, index and last commit now agree, so git status has nothing to list. The log stays out of history."
    run:
      cmd: git commit -m "Add the admin scripts"
      out: |
        [main (root-commit) 0546db8] Add the admin scripts
         3 files changed, 10 insertions(+)
         create mode 100644 .gitignore
         create mode 100755 backup-home
         create mode 100755 disk-report
      hl: {"(root-commit) 0546db8": ok}
    tables: {"where each file is": {set: [[".gitignore", "yes", "yes", "0546db8"], [backup-home, "yes", "yes", "0546db8"], [disk-report, "yes", "yes", "0546db8"]]}}
    mark: {"where each file is": {".gitignore": {HEAD: ok}, backup-home: {HEAD: ok}, disk-report: {HEAD: ok}}}
```

**Task 2.** Make the first commit: the two scripts and a `.gitignore` that leaves every `.log` file out.

```bash on:srv1
printf '*.log\n' > .gitignore
git status
git add .
git status
git commit -m "Add the admin scripts"
git log
```

| Command | What it does |
|---|---|
| `printf '*.log\n' > .gitignore` | writes a one-line file holding the pattern `*.log`: any name that ends in `.log` (gitignore(5)) |
| `git status` | shows the files again, now without the log |
| `git add .` | stages everything in `.`, the current folder, except ignored files |
| `git status` | shows what is staged |
| `git commit -m "Add the admin scripts"` | makes the commit; `-m` gives the message on the command line, so no editor opens |
| `git log` | lists the commits, newest first |

### What happened

Once `.gitignore` held `*.log`, the second `git status` listed `.gitignore`, `backup-home` and `disk-report`, and no longer showed the log. `git add .` staged those three (`Changes to be committed: new file: ...`), and the commit printed what it stored:

```text
[main (root-commit) 0546db8] Add the admin scripts
 3 files changed, 10 insertions(+)
 create mode 100644 .gitignore
 create mode 100755 backup-home
 create mode 100755 disk-report
```

| Piece | Means |
|---|---|
| `main` | the branch the commit went on |
| `root-commit` | the commit has no parent: it is the first |
| `0546db8` | the start of the commit's name (its hash) |
| `3 files changed, 10 insertions(+)` | Git counts lines: the three new files hold 10 lines between them (1 in `.gitignore`, 3 in `backup-home`, 6 in `disk-report`) |
| `create mode 100644` / `100755` | a new file, and its mode. `100755` is Git's record that the scripts are executable; Git stores that one permission bit and no owner. |

`git log` shows the commit's full name, author and date:

```text
commit 0546db8ef741a1a9b1bad17d3e52cf39cd20f313
Author: Office Admin <admin@example.net>
Date:   Tue Dec 15 17:07:43 2026 +0000

    Add the admin scripts
```

The first line is the full 40-digit name; the author is the identity from Task 1; the message is indented below. Your commit name will differ, because it hashes your time too.

`git check-ignore -v disk-report.log` names the rule that hid the log: `.gitignore:1:*.log`, that is file, line number and pattern. The `.gitignore` is itself committed, so everyone who clones the repository ignores the same files (gitignore(5)).

**The limit of an ignore rule.** It only stops Git from picking up *new* files. If the log had been committed before the rule was written, Git would go on tracking it, and the rule would seem broken. Git's own list of frequent questions covers this case: the ignore file makes sure that files not yet tracked stay that way ([gitfaq(7)](https://git-scm.com/docs/gitfaq)). That is a good reason to write the rule first, as you did here.

```quiz
question: "You edit disk-report and run git commit without git add. What goes into the commit?"
choices:
  - text: "Nothing new: git commit records the index, and the edit is only in the working tree"
    correct: true
    why: "git commit turns the staging area into a commit; a change you haven't staged isn't in it. (git commit -a stages tracked files for you first.)"
  - text: "The edit, because Git watches the folder"
    why: "Git only looks when you run it, and commit takes what was staged."
  - text: "Every file in the folder, including disk-report.log"
    why: "Ignored files are never added unless you force it, and commit never adds files by itself."
```

## Part 2 — What changed: status, diff and the objects

### The idea

The team wants `disk-report` to warn earlier, at 80% full. Before you commit a change, you want to see it exactly. A file can now differ between three places, so there are three different questions:

- What have I changed but not staged?
- What have I staged?
- What differs from the last commit?

**Why look at all, if you made the change yourself?** Because the comparison shows what you *did*, and your memory holds what you *meant*. The two differ more often than anyone likes: a stray key press, a debugging line left in, a second file changed by accident. Reading the difference takes seconds before a commit. Afterwards, the mistake is part of the history.

### How git diff compares

`git diff` answers each question with a different form:

| Command | Compares | Answers |
|---|---|---|
| `git diff` | working tree against the index | what `git add` would still pick up |
| `git diff --staged` | the index against the last commit (`HEAD`) | what `git commit` would record |
| `git diff HEAD` | working tree against the last commit | everything since the last commit |

(`--cached` is the same as `--staged`; git-diff(1).) `git status --short` puts two of these answers side by side in two columns: the left one for the index, the right one for the working tree.

### Inside the first commit

First look inside the commit you made. `git cat-file -p` prints an object:

```bash on:srv1
git cat-file -p HEAD
git cat-file -p 'HEAD^{tree}'
printf '*.log\n' | git hash-object --stdin
```

| Command | What it does |
|---|---|
| `git cat-file -p HEAD` | prints the commit that `HEAD` names; `-p` prints it in readable form |
| `git cat-file -p 'HEAD^{tree}'` | `^{tree}` means "the tree of this commit" (gitrevisions(7)); the quotes keep the shell from touching the special characters |
| `printf '*.log\n' \| git hash-object --stdin` | computes the name Git would give the text `*.log` and a newline; `--stdin` reads the content from the pipe |

```text
tree 1abafdede0b62ef3772d22a391f75b7828fb1f84
author Office Admin <admin@example.net> 1797354463 +0000
committer Office Admin <admin@example.net> 1797354463 +0000

Add the admin scripts
100644 blob 397b4a7624e35fa60563a9c03b1213d93f7b6546	.gitignore
100755 blob 6d3791f06f8427527172d4889ae7b359653d357d	backup-home
100755 blob 9f56f92e863a340e940fa2a4fea762dda87bcce0	disk-report
```

```text
397b4a7624e35fa60563a9c03b1213d93f7b6546
```

The first five lines are the commit:

- `tree 1abafde…` is the snapshot it points at. There is no `parent` line, because this is the first commit.
- `author` and `committer` are who wrote the change and who committed it, here the same. `1797354463` is the time in seconds since 1 January 1970 (git-commit(1), "Date formats"), which is Tue Dec 15 17:07:43 2026, the date `git log` showed. `+0000` is the time zone.
- After a blank line comes the message.

The next three lines are the tree. Each has a mode (`100644` a file, `100755` an executable file), the object type (`blob`), the blob's name, and the file name.

So the commit names a tree, and the tree names three blobs. `git hash-object` hashed the text `*.log` the way Git does and got the very name of the `.gitignore` blob: a blob's name comes from its content alone. Your tree and blob names match these if your files do; only the commit name, which includes a time, differs.

**Where the change went.** Notice what is missing. No object says "limit went from 90 to 80", or anything like it. Git stores states, and works out differences when you ask for them. This surprises people who picture version control as a list of edits. It explains why comparing two commits a year apart is no harder for Git than comparing neighbors.

**Predict.** You change `limit=90` to `limit=80` and stage it, then edit the comment line. What will `git diff` show, and what `git diff --staged`?

**Task 3.** Change the limit and stage it. Then fix the comment, which says "fuller than" though the script tests `>=`. Compare the three places before you commit both changes together:

```bash on:srv1
sed -i 's/^limit=90$/limit=80/' disk-report
git add disk-report
sed -i 's/^# disk-report: list file systems that are fuller than the limit$/# disk-report: list file systems that are at least limit percent full/' disk-report
git status --short
git diff
git diff --staged
git diff HEAD --stat
git add disk-report
git commit -m "disk-report: warn at 80% full"
git log --oneline
```

| Command | What it does |
|---|---|
| `sed -i 's/^limit=90$/limit=80/' disk-report` | edits the file in place (`-i`). `s/old/new/` replaces the text between the first two slashes with the text after them; `^` and `$` mean the start and end of the line, so only a line that is exactly `limit=90` changes. |
| `git add disk-report` | stages the new limit |
| the second `sed -i 's/…/…/'` | replaces the whole comment line the same way |
| `git status --short` | one line per changed file, with the two status columns |
| `git diff` | working tree against the index |
| `git diff --staged` | the index against the last commit |
| `git diff HEAD --stat` | working tree against the last commit; `--stat` prints only a count of changed lines per file |
| `git add disk-report`, `git commit -m …` | stages the comment too, and commits both |
| `git log --oneline` | one line per commit: the short name and the message |

```show
title: "Three places, three diffs"
text: "Step through Task 3: one change staged, a second only in the working tree, and what each git diff compares. The label on each line says what git diff would show between those two places."
simplifies: "Each place is drawn as one box holding disk-report; git diff really compares every tracked file, line by line."
stage:
  nodes:
    wt: {at: [60, 120], icon: "📂", label: "working tree"}
    index: {at: [280, 120], icon: "📋", label: "index"}
    head: {at: [500, 120], icon: "🗄", label: "HEAD (last commit)"}
  links:
    - wt-index
    - index-head
tables:
  "disk-report in each place":
    columns: [place, limit, comment says]
    rows:
      - [working tree, "90", fuller than]
      - [index, "90", fuller than]
      - [HEAD, "90", fuller than]
simulate:
  - caption: "sed changes limit=90 to limit=80 in the working tree only. git status --short shows ' M': nothing staged (left column blank), modified in the working tree (right column M)."
    tables: {"disk-report in each place": {set: [[working tree, "80", fuller than]]}}
    ports: {wt:index: {text: "git diff: limit", tone: warn}}
  - caption: "git add copies the file into the index. Now git diff (working tree against index) is empty, and git diff --staged (index against HEAD) shows the limit."
    send: [{from: wt, to: index, label: "git add", color: "#1c7ed6"}]
    tables: {"disk-report in each place": {set: [[index, "80", fuller than]]}}
    ports: {wt:index: null, index:head: {text: "--staged: limit", tone: warn}}
  - caption: "The comment is fixed in the working tree only. Status is MM: one change staged, another not. git diff shows only the comment; git diff HEAD shows both."
    tables: {"disk-report in each place": {set: [[working tree, "80", at least]]}}
    ports: {wt:index: {text: "git diff: comment", tone: warn}}
  - caption: "git add stages the comment too, and git commit records both in one commit. All three places agree again, and main has its second commit: two lines changed in disk-report."
    send: [{from: wt, to: index, label: "git add", color: "#1c7ed6"}, {from: index, to: head, label: "git commit", color: "#2b8a3e", at: 0.5}]
    tables: {"disk-report in each place": {set: [[index, "80", at least], [HEAD, "80", at least]]}}
    ports: {wt:index: null, index:head: null}
```

### What happened

`git status --short` said `MM disk-report`: modified in the index and again in the working tree. `git diff` showed only the comment, with the index's version as the old side. These are the first lines of it:

```text
diff --git a/disk-report b/disk-report
index e18c599..d850f27 100755
--- a/disk-report
+++ b/disk-report
@@ -1,5 +1,5 @@
 #!/bin/sh
-# disk-report: list file systems that are fuller than the limit
+# disk-report: list file systems that are at least limit percent full
 limit=80
```

| Line | Means |
|---|---|
| `diff --git a/disk-report b/disk-report` | the file compared; `a/` is the old side, `b/` the new |
| `index e18c599..d850f27 100755` | the names of the two blobs compared, and the file's mode |
| `--- a/…`, `+++ b/…` | which side is marked `-` and which `+` |
| `@@ -1,5 +1,5 @@` | this piece starts at line 1 and covers 5 lines, in the old and in the new version |
| a line starting with a space | unchanged, shown for context |
| `-` / `+` | a line taken out / a line put in. A changed line shows as one of each. |

`git diff --staged` showed only the limit (`-limit=90`, `+limit=80`), against the committed blob `9f56f92`. `git diff HEAD --stat` counted both: `2 insertions(+), 2 deletions(-)`, one changed line each for the limit and the comment. The blob `e18c599` in the `index` line is the one Git made when you staged the limit.

`git log --oneline` now shows two commits, newest first, each by its short name:

```text
79a5f16 disk-report: warn at 80% full
0546db8 Add the admin scripts
```

`git cat-file -p HEAD` shows the new commit's `parent 0546db8ef741...` line. Its tree lists `.gitignore` and `backup-home` with the same blob names as before (`397b4a7`, `6d3791f`): only `disk-report` got a new blob, `d850f27`.

**What this saves.** Two of the three files cost nothing to record again, because the new tree simply repeats their names. In a repository with a thousand files, a one-line fix adds one blob for the file, a new tree for each folder on the path to it, and one commit. That is how Git can record "everything" each time without filling your disk.

```show
title: "What the second commit is made of"
text: "Step through the objects behind main after Task 3, as git cat-file -p prints them: a commit names a tree (the folder) and its parent commit; a tree names one blob (file content) per file."
simplifies: "Names are cut to seven digits. The two trees share the .gitignore and backup-home blobs, so those appear twice here but are stored once. Your commit names differ (they include the time); the tree and blob names match if your files do."
scene:
  type: tree
  from: "bash-git README run (git 2.47.3); tree 5acc253 from git write-tree on the lab's own files"
  nodes:
    - {id: c2, label: "commit 79a5f16 (main)"}
    - {id: t2, parent: c2, label: tree 5acc253, hidden: true}
    - {id: gi2, parent: t2, label: .gitignore 397b4a7, hidden: true}
    - {id: bh2, parent: t2, label: backup-home 6d3791f, hidden: true}
    - {id: dr2, parent: t2, label: disk-report d850f27, hidden: true}
    - {id: c1, parent: c2, label: "parent: commit 0546db8", hidden: true}
    - {id: t1, parent: c1, label: tree 1abafde, hidden: true}
    - {id: gi1, parent: t1, label: .gitignore 397b4a7, hidden: true}
    - {id: bh1, parent: t1, label: backup-home 6d3791f, hidden: true}
    - {id: dr1, parent: t1, label: disk-report 9f56f92, hidden: true}
simulate:
  - caption: "main names commit 79a5f16. A commit holds a tree, a parent, the author, the committer and the message."
    mark: {c2: {text: main, tone: info}}
  - caption: "Its tree is the whole folder as it was at that commit: three files, each a mode, a blob name and a file name."
    add: [t2, gi2, bh2, dr2]
  - caption: "Its parent line leads back to 0546db8, the first commit, which has no parent. Following parents is how git log walks history."
    add: [c1, t1, gi1, bh1, dr1]
    mark: {c1: {text: no parent, tone: muted}}
  - caption: "Both trees name the same .gitignore and backup-home blobs: content that didn't change is stored once. Only disk-report has a new blob, d850f27."
    mark: {gi1: {text: same, tone: ok}, gi2: {text: same, tone: ok}, bh1: {text: same, tone: ok}, bh2: {text: same, tone: ok}, dr2: {text: new, tone: warn}}
  - caption: "So the second commit added just three objects: one commit, one tree and one blob."
    mark: {c2: {text: new, tone: warn}, t2: {text: new, tone: warn}}
```

```quiz
question: "git status --short shows MM disk-report. What will git commit record for that file?"
choices:
  - text: "The staged version, without the change made after git add"
    correct: true
    why: "The left M is the index, the right M the working tree; commit takes the index."
  - text: "The file as it is now in the working tree"
    why: "Only if you git add it again first."
  - text: "Nothing, because the file has unstaged changes"
    why: "Unstaged changes don't block a commit; they stay behind in the working tree."
```

```quiz
question: "Two admins on different servers commit the same file with the same content. Are the blobs' names the same?"
choices:
  - text: "Yes: a blob's name is a hash of its content alone"
    correct: true
    why: "You saw it: git hash-object on the text *.log gave the .gitignore blob's name."
  - text: "No: the name includes the server and the time"
    why: "That is true of a commit (author and time), not of a blob."
```

## Part 3 — Trying a change on a branch

### The idea

You want to add a new script, but `main` is what you run, and a half-finished version shouldn't get in its way. A **branch** lets you commit on a separate line, and bring the work into `main` only when it is ready.

In Git a branch costs almost nothing. It is a 41-byte file holding a commit's name, and making one copies no files (Pro Git §3.1).

**Why cheap branches change how people work.** In many older tools, making a branch meant copying the project's files into another folder, which could take seconds or even minutes ([Pro Git §3.1](https://git-scm.com/book/en/v2/Git-Branching-Branches-in-a-Nutshell)). People do an expensive thing rarely, so they saved up large changes and merged them with dread. When a branch costs nothing, you can make one for a ten-minute experiment and throw it away.

The catch is that branches pile up. Delete a branch once it is merged, or the list stops telling you what is really being worked on.

### How it works

- `git switch -c add-uptime` makes a branch pointing at the current commit and moves `HEAD` to it.
- A commit on that branch moves only that branch forward; `main` stays where it was.
- `git switch main` moves `HEAD` back and rewrites the working tree to `main`'s snapshot.
- `git merge add-uptime`, run on `main`, brings in the other branch. If `main` hasn't moved since the branch was made, Git needs no new commit. It just moves `main` forward to the branch's commit: a **fast-forward**. If both had new commits, Git would make a **merge commit** with two parents (Pro Git §3.2).

**Two commands with one parent.** Older guides use a single command, checkout, both to change branch and to throw away edits to a file. Those are very different things to get wrong. Git 2.23 introduced switch and restore to split the two jobs ([Git 2.23 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/2.23.0.adoc)). This lab uses the newer pair. You will still see checkout in scripts and articles written before it, and on servers with an older Git.

**Predict.** After you switch back to `main`, will `ls` list `uptime-report`?

```show
title: "Branches are pointers that move"
text: "Step through Task 4: a branch is made, gets a commit, and main catches up by fast-forward."
simplifies: "Only the three commits of this repository are drawn; a merge of two branches that both moved would make a fourth commit with two parents, not shown. Short IDs are the README run's; yours differ."
scene:
  type: tree
  layout: graph
  from: "bash-git, git 2.47.3 on srv1 (README run: git log --oneline --decorate)"
  rows: [main, add-uptime]
  pins: {HEAD: muted, main: info, add-uptime: ok}
  nodes:
    - {id: 0546db8, row: main, label: Add the admin scripts}
    - {id: 79a5f16, row: main, parents: [0546db8], label: "disk-report: 80%"}
    - {id: c0a1163, row: add-uptime, parents: [79a5f16], label: Add uptime-report, hidden: true}
start: {pins: {main: 79a5f16, HEAD: 79a5f16}}
simulate:
  - caption: "Before the task: main points at 79a5f16, and HEAD at main. The third commit doesn't exist yet."
  - caption: "git switch -c add-uptime makes a second pointer at the same commit and moves HEAD to it. No file changes."
    pins: {add-uptime: 79a5f16}
  - caption: "The commit of uptime-report, c0a1163, gets 79a5f16 as its parent. Only add-uptime, the branch HEAD is on, moves to it: git log shows (HEAD -> add-uptime) and (main) one commit apart."
    add: [c0a1163]
    pins: {add-uptime: c0a1163, HEAD: c0a1163}
  - caption: "git switch main moves HEAD back; uptime-report vanishes from the working tree, because main's snapshot doesn't have it."
    pins: {HEAD: 79a5f16}
  - caption: "git merge add-uptime prints Updating 79a5f16..c0a1163, Fast-forward: main is an ancestor of add-uptime, so Git just moves main forward. No new commit."
    pins: {main: c0a1163, HEAD: c0a1163}
```

**Task 4.** On a new branch `add-uptime`, add a script `uptime-report` and commit it. Switch back to `main`, look, then merge the branch:

```bash on:srv1
git switch -c add-uptime
printf '#!/bin/sh\n# uptime-report: how long the server has run, and its load\nuptime\n' > uptime-report
chmod 755 uptime-report
git add uptime-report
git commit -m "Add uptime-report"
git log --oneline --decorate --all
git switch main
ls
git merge add-uptime
git log --oneline --decorate
```

| Command | What it does |
|---|---|
| `git switch -c add-uptime` | `-c` creates the branch `add-uptime` and switches to it |
| `printf '…' > uptime-report` | writes a three-line script: the `#!` line, a comment, and `uptime` |
| `chmod 755 uptime-report` | makes it executable |
| `git add …`, `git commit -m …` | stages and commits it, on `add-uptime` |
| `git log --oneline --decorate --all` | one line per commit; `--decorate` shows which branches point where; `--all` includes every branch, not just the current one |
| `git switch main` | back to `main` |
| `ls` | what the working tree holds now |
| `git merge add-uptime` | brings `add-uptime` into `main` |
| `git log --oneline --decorate` | `main`'s history, with its pointers |

### What happened

Before the switch, `--decorate` printed which pointers name which commit:

```text
c0a1163 (HEAD -> add-uptime) Add uptime-report
79a5f16 (main) disk-report: warn at 80% full
0546db8 Add the admin scripts
```

`HEAD -> add-uptime` means `HEAD` is on the branch `add-uptime`. It is the content of `.git/HEAD`: `ref: refs/heads/add-uptime`. The file `.git/refs/heads/add-uptime` holds just `c0a11631ba9d...`. `(main)` on the line below shows `main` still at the second commit.

After `git switch main`, `ls` listed `backup-home`, `disk-report` and `disk-report.log` only. `uptime-report` was not lost: it is in a commit that `main` doesn't reach yet. The merge said so:

```text
Updating 79a5f16..c0a1163
Fast-forward
 uptime-report | 3 +++
 1 file changed, 3 insertions(+)
 create mode 100755 uptime-report
```

`Updating 79a5f16..c0a1163` is `main` moving from its old commit to the new one. `Fast-forward` says no merge commit was needed. The last three lines count what arrived: one file of three lines, executable.

Afterwards, `c0a1163 (HEAD -> main, add-uptime)` shows both branches on the same commit. A branch that is merged can be deleted with `git branch -d add-uptime`; its commits stay, because `main` reaches them.

```quiz
question: "What does git switch -c add-uptime copy?"
choices:
  - text: "Nothing but a commit name: it writes a new pointer and moves HEAD"
    correct: true
    why: "A branch is a small file holding a commit's name; the snapshot is shared."
  - text: "Every file in the working tree, into a new folder"
    why: "Git has one working tree here; switching rewrites it, it doesn't copy it."
  - text: "The whole history, so the branch can't damage main"
    why: "Both branches share the same commits; main is safe because commits on add-uptime don't move main."
```

## Part 4 — Sharing the repository over SSH

### The idea

The history still lives only on `srv1`. You want to edit the scripts on your workstation and send the changes back, and you want a second copy of every commit. Git does this with **remotes**. A remote is another repository that you **clone** (copy) once, and then **push** to (send commits) and fetch from (collect commits).

**Why there is no "real" copy.** To Git, your clone and the server's repository are equals. Each has every commit, and neither is in charge. Teams agree to *treat* one of them as the meeting point, and that is a custom, not a feature. The benefit is that you can commit, compare and branch on a train with no network. The cost is a second step that beginners forget: a commit you haven't pushed exists on one disk only.

### How it works

**A bare repository.** A repository you push to is normally **bare**: the contents of a `.git` folder, with no working tree. It is only a meeting point, so there is nothing to check out on the server (Pro Git §4.2). Git also refuses, by default, to push into the branch that a repository with a working tree has checked out (git-config(1), `receive.denyCurrentBranch`). `git clone --bare` makes a bare repository from an existing one.

**Why Git protects a checked-out branch.** Imagine that someone pushes new commits into the very branch you have open. The branch would jump forward, while your files stayed as they were. Git would then compare your old files with the new commit, and report that you had undone your colleague's work. The manual calls such a push potentially dangerous, because it leaves the branch out of step with the index and the files ([git-config(1)](https://git-scm.com/docs/git-config)).

A bare repository has no files to fall out of step, so the problem can't arise.

**An account to own it.** Following Pro Git §4.4, `srv1` has an account `git` to own the shared repository. At start-up the lab already gave that account `ws1`'s public key. `ws1` made a key pair with `ssh-keygen`, and `/home/git/.ssh/authorized_keys` on `srv1` holds the public half (`ssh-ed25519 AAAA... root@ws1`). So `ws1` can log in as `git` without a password. How to set up and harden key logins is the subject of module 32-linux-security; here you only use it.

**Why SSH, and what else there is.** Git can move data in four ways: through a shared folder, over the Hypertext Transfer Protocol (HTTP), over SSH, and with its own simple protocol ([Pro Git §4.1](https://git-scm.com/book/en/v2/Git-on-the-Server-The-Protocols)). SSH suits a small office well. The server already runs it, it encrypts the connection, and it knows who is asking, because each person has a key.

Its drawback is that everyone needs an account or a key, even just to read. That is why public projects usually offer HTTP as well.

**The address.** `git@192.168.1.10:/srv/git/adminscripts.git` is Git's short SSH form, `user@host:path` (git-clone(1), section `GIT URLS`):

| Part | Value | Means |
|---|---|---|
| user | `git` | the account to log in as on the server |
| host | `192.168.1.10` | `srv1` |
| path | `/srv/git/adminscripts.git` | where the bare repository is on `srv1` |

**What runs.** For a clone, Git runs `ssh git@192.168.1.10` with the command `git-upload-pack '/srv/git/adminscripts.git'`; for a push, `git-receive-pack`. Those programs run on `srv1` as `git`. They tell the client what branches the repository has, and send or receive a **packfile**: the missing objects, compressed together (Pro Git §10.6).

```show
title: "A clone and a push over SSH"
text: "Step through ws1 cloning srv1's bare repository, then pushing one commit back, as ssh -v reported it. ssh carries Git: srv1's SSH server logs ws1 in as git and starts one Git program, which reads or writes the repository."
simplifies: "The key exchange, the want/have talk and the packfile itself are each one message; ssh -v prints about 50 lines per connection. Commit names are this run's (they include the time), so they differ from the README's and yours. The run accepted the host key with StrictHostKeyChecking=accept-new, as answering yes does."
scene:
  type: ladder
  from: "bash-git, a fresh run: GIT_SSH_COMMAND='ssh -v' on ws1, OpenSSH 10.0p2, git 2.47.3"
  parties: [{ws1: "ws1: git and ssh"}, {sshd: "srv1: SSH server"}, {pack: "srv1: Git program"}]
simulate:
  - caption: "git clone runs ssh to 192.168.1.10, port 22. srv1 shows its host key; ws1 has never seen it, so it asks, and stores the key in ~/.ssh/known_hosts: Permanently added '192.168.1.10' (ED25519)."
    send:
      - {from: ws1, to: sshd, label: "connect, port 22"}
      - from: sshd
        to: ws1
        label: "host key ED25519"
        at: 0.6
        pdu: {proto: SSH host key, type: ED25519, fingerprint: "SHA256:vtWZlWL/gr9+kGk6…"}
    mark: {ws1: {text: "new key: trust it?", tone: warn}}
  - caption: "Key login: ws1 offers its public key, and srv1 finds it on line 1 of /home/git/.ssh/authorized_keys. No password is asked: Authenticated to 192.168.1.10 using publickey."
    send:
      - {from: ws1, to: sshd, label: "Offering public key (ED25519)"}
      - {from: sshd, to: ws1, label: "Server accepts key", at: 0.6}
    mark: {sshd: {text: "user git, key login", tone: ok}}
  - caption: "ws1 asks for one command, and srv1 runs it as git: Sending command: git-upload-pack '/srv/git/adminscripts.git'. That program sends the repository's branches."
    send:
      - {from: ws1, to: sshd, label: "git-upload-pack '/srv/git/…'"}
      - {from: sshd, to: pack, label: "start it, as user git", at: 0.6}
    mark: {pack: {text: git-upload-pack, tone: info}}
  - caption: "upload-pack sends the branches, then every object as one compressed packfile. ws1 has the whole history: git log shows ea697db with main, origin/main and origin/add-uptime, then e7d0dd3 and 5c9af21."
    send: [{from: pack, to: ws1, label: "branches, then the packfile"}]
    mark: {ws1: {text: "3 commits, origin/main", tone: ok}}
  - caption: "After the fix to backup-home is committed on ws1, git push logs in the same way and runs the other program: Sending command: git-receive-pack '/srv/git/adminscripts.git'."
    send:
      - {from: ws1, to: sshd, label: "git-receive-pack '/srv/git/…'"}
      - {from: sshd, to: pack, label: "start it, as user git", at: 0.6}
    mark: {pack: {text: git-receive-pack, tone: info}}
  - caption: "ws1 sends only what srv1 lacks: the one new commit, its tree and one blob. receive-pack moves main forward, and git push prints ea697db..da893c0 main -> main."
    send:
      - {from: ws1, to: pack, label: "packfile: 1 commit, 1 tree, 1 blob"}
      - {from: pack, to: ws1, label: "main: ea697db..da893c0", at: 0.6}
    mark: {pack: {text: "main → da893c0", tone: ok}}
```

**Task 5.** On `srv1`, make the bare repository and give it to `git`. Then look at it as `root`, and as `git`:

```bash on:srv1
git clone --bare /root/adminscripts /srv/git/adminscripts.git
chown -R git:git /srv/git/adminscripts.git
ls /srv/git/adminscripts.git
git -C /srv/git/adminscripts.git log --oneline
sudo -u git git -C /srv/git/adminscripts.git log --oneline
```

| Command | What it does |
|---|---|
| `git clone --bare /root/adminscripts /srv/git/adminscripts.git` | copies the repository at the first path into a new bare repository at the second. The `.git` ending is the usual name for a bare repository. |
| `chown -R git:git …` | makes user `git` and group `git` the owner; `-R` does it for every file and folder inside |
| `ls /srv/git/adminscripts.git` | what a bare repository holds |
| `git -C /srv/git/adminscripts.git log --oneline` | `-C PATH` runs Git as if it had been started in that folder; here as `root` |
| `sudo -u git git -C … log --oneline` | the same command, run as the user `git` (`sudo -u`) |

`ls` shows `HEAD`, `config`, `objects`, `refs` and the rest, but no scripts. That is the bare repository: Git's own files, no working tree.

`root` gets `fatal: detected dubious ownership in repository at '/srv/git/adminscripts.git'`. Git refuses to work in a repository another user owns, because a repository's configuration can make Git run programs (git-config(1), `safe.directory`). As `git`, the owner, the log lists the same three commits.

**Where this check came from.** It closes a real security hole. On a machine shared by several users, an attacker could leave a repository in a folder *above* the one you were working in. Your Git would find it, read its settings and run a program named there, as you. Git now stops at a folder that belongs to someone else ([GitHub, "Git security vulnerability announced"](https://github.blog/open-source/git/git-security-vulnerability-announced/)). So the message appears even here, where nothing is wrong: being root doesn't make the folder yours.

<details class="deeper"><summary>Going deeper: when the hole was closed</summary>

The security hole behind Git's "dubious ownership" message was published on 12 April 2022, and Git 2.35.2 closed it ([GitHub, "Git security vulnerability announced"](https://github.blog/open-source/git/git-security-vulnerability-announced/)).

</details>

**Predict.** The clone in Task 6 copies every object the repository holds. Count the commits, trees and blobs you have made so far: how many objects will `ws1` receive?

**Task 6.** On `ws1`, clone the repository over SSH. On first contact, `ssh` will ask whether to trust `srv1`'s host key. Before you answer, print the fingerprint on `srv1`'s own terminal, so you have something to compare against:

**Why SSH asks you, of all people.** On first contact, your computer has never seen this server and has nothing to compare it with. The designers of SSH knew this was a weak moment. They let programs offer an unchecked first connection because they saw ease of use as critical: security doesn't improve "if the new solutions are not used" ([Request for Comments (RFC) 4251 §4.1](https://www.rfc-editor.org/rfc/rfc4251.html#section-4.1)).

The RFC series is where Internet standards are published. The same section suggests checking the fingerprint by another route, such as the telephone. Looking at the server's own terminal is exactly that.

```bash on:srv1
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

`-l` prints a key's fingerprint and `-f` names the key file (ssh-keygen(1)). Look for the part that starts `SHA256:`.

Then, on `ws1`, start the clone. It stops at the host key question: answer `yes` only if the fingerprint matches.

```bash on:ws1
cd /root
git clone git@192.168.1.10:/srv/git/adminscripts.git
```

When the clone has finished, look at what you got:

```bash on:ws1
cd adminscripts
git remote -v
git log --oneline --decorate
```

| Command | What it does |
|---|---|
| `git clone git@192.168.1.10:/srv/git/adminscripts.git` | copies the repository over SSH into a new folder named after it, `adminscripts`, and records where it came from as the remote `origin` |
| `git remote -v` | lists the remotes; `-v` adds their addresses |
| `git log --oneline --decorate` | the history, with the branches that point at each commit |

**Task 7.** `backup-home` fails on `srv1`: `./backup-home` prints `tar (child): /srv/backups/home-2026-12-15.tar.gz: Cannot open: No such file or directory`, because the folder is `/srv/backup`. Fix it on `ws1`, commit and push. `ws1` is a separate machine, so give Git your identity there too:

```bash on:ws1
git config --global user.name "Office Admin"
git config --global user.email admin@example.net
sed -i 's|/srv/backups/|/srv/backup/|' backup-home
git diff
git commit -am "backup-home: write to /srv/backup, the folder that exists"
git status
git push
```

| Command | What it does |
|---|---|
| `git config --global …` | your identity on `ws1`, as in Task 1 |
| `sed -i 's\|/srv/backups/\|/srv/backup/\|' backup-home` | the same `s` command as in Task 3, with `\|` as the separator, because the text itself contains `/` |
| `git diff` | shows the one-line change before you commit it |
| `git commit -am "…"` | `-a` stages every tracked file that changed, then commits; `-m` gives the message |
| `git status` | compares your branch with `origin/main` |
| `git push` | sends your new commit to `origin` and moves its `main` |

Then on `srv1`, look at what arrived:

```bash on:srv1
sudo -u git git -C /srv/git/adminscripts.git log --oneline
```

### What happened

The clone first asked about the host key. `srv1` makes new host keys every time the lab starts, so your fingerprint differs from this one; it must match the one `ssh-keygen -lf` printed on `srv1`:

```text
Cloning into 'adminscripts'...
The authenticity of host '192.168.1.10 (192.168.1.10)' can't be established.
ED25519 key fingerprint is SHA256:zEmiSdqllQukRefukqWB/b+jf4dQdRnFQ+j4GiiUDqo.
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
Warning: Permanently added '192.168.1.10' (ED25519) to the list of known hosts.
remote: Enumerating objects: 11, done.
```

Read it top to bottom: `ssh` has never seen this host, shows the key's type (`ED25519`) and fingerprint, and asks. After `yes` it stores the key in `~/.ssh/known_hosts`, so it won't ask again. The `remote:` lines come from `git-upload-pack` on `srv1`, which counted and compressed the objects. Then `Receiving objects: 100% (11/11), done.`: three commits, their three trees and five blobs, 11 objects in all.

`git remote -v` names `origin`, the remote a clone sets up, at `git@192.168.1.10:/srv/git/adminscripts.git`. The log shows `origin/main` and `origin/add-uptime`: `ws1`'s record of where `srv1`'s branches were.

`git commit -am` staged the tracked file and committed it in one step. `git status` said `Your branch is ahead of 'origin/main' by 1 commit.` The push sent it:

```text
To 192.168.1.10:/srv/git/adminscripts.git
   c0a1163..06423d6  main -> main
```

`To …` is where it went. `c0a1163..06423d6` is `srv1`'s `main` moving from its old commit to your new one, and `main -> main` means your `main` updated the remote's `main` (git-push(1), "Output"). `srv1`'s repository now lists `06423d6 backup-home: write to /srv/backup, the folder that exists` on top.

`/root/adminscripts` on `srv1` doesn't have it yet. It is another clone, and would get the fix with `git pull` from the shared repository once it has that as a remote.

**Why this is worth noticing.** A push changes the meeting point, and nothing else. The scripts that srv1 really runs are still the old ones, and the backup still fails, although every log says it is fixed. "It's merged" and "it's running" are different facts. The second question at the end of this lab asks you to close that gap.

```quiz
question: "Why is srv1's shared repository bare?"
choices:
  - text: "It is only a meeting point: nobody edits files there, and Git by default refuses a push into a checked-out branch"
    correct: true
    why: "A bare repository has no working tree; a push updates objects and branches and nothing else."
  - text: "Because SSH can only reach bare repositories"
    why: "SSH runs git-upload-pack or git-receive-pack on any repository path; bare is a choice for shared repositories."
  - text: "To save space by leaving out old commits"
    why: "A bare clone has the full history; it leaves out only the working tree."
```

```quiz
question: "After git commit on ws1, git status says ahead of 'origin/main' by 1 commit. What does srv1 have?"
choices:
  - text: "Not that commit yet: a commit is local until you push it"
    correct: true
    why: "origin/main is ws1's memory of srv1's main; git push sends the commit and moves srv1's main."
  - text: "The commit, because clones stay in sync"
    why: "Git never syncs by itself; clone, fetch and push are explicit."
```

## Summary

- Git records a snapshot of every file at each commit, and stores an unchanged file only once.
- Content moves from the working tree to the staging area to the repository. You choose what goes into a commit by staging it.
- Every object is named by a hash of its content, and a commit's content includes its parent's name. So one commit's name fixes the whole history before it.
- You made a repository, gave Git your identity, and committed two scripts and an ignore file that keeps the log out. An ignore rule only affects files that Git doesn't track yet.
- You compared the working tree, the index and the last commit with three forms of the diff command before you committed.
- A branch is a small file that holds one commit's name. Your merge was a fast-forward, because main had not moved since the branch was made.
- You shared the history through a bare repository over SSH, checked the host key's fingerprint, and pushed a fix from ws1.
- A push updates the shared repository only. The scripts that srv1 runs stay old until that folder gets the new commit too.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Commit | A recorded state: a snapshot, its parent, an author, a time and a message | Concepts for this lab |
| Working tree | The files you see and edit | Concepts for this lab |
| Staging area (index) | The next commit, as you are assembling it | Concepts for this lab |
| Blob | An object that holds one file's content and nothing else | Git's three kinds of object |
| Tree | An object that lists one directory's names, modes and contents | Git's three kinds of object |
| Hash | A name computed from content; different content gives a different name | Git's three kinds of object |
| Branch | A movable name for one commit | Part 3 |
| Fast-forward | A merge that only moves the branch forward, with no new commit | Part 3 |
| Remote | Another repository that you push to and fetch from | Part 4 |
| Clone | A full copy of a repository, history included | Part 4 |
| Bare repository | A repository with no working tree, used as a meeting point | Part 4 |
| Host key fingerprint | A short form of a server's key, which you compare before you trust the server | Part 4 |

## Verify

```console
labctl check bash-git
```

The **Checks** panel runs the same checks.

## Security lens

- Never commit secrets. A password or private key in one commit stays in every clone's history even after a later commit deletes the file; `.gitignore` the files that hold them before the first `git add`.
- The host key question is the one moment SSH can't protect you: compare the fingerprint from the server's own console (`ssh-keygen -lf`), never just type `yes`.
- `dubious ownership` is a guard, not a nuisance: a repository's `.git/config` and hooks can run commands as whoever uses it, so don't silence it with `safe.directory = *` for repositories other people can write.
- The `git` account only needs to run Git. Pro Git §4.4 restricts it with `git-shell`, so a key that leaks can push but not log in; module 32-linux-security covers restricting keys.
- `git log` and `git diff` are an audit trail only as good as the identities in them: `user.email` is whatever the committer typed. Signed commits (`git commit -S`) prove who made them.

## Further consideration

1. Someone pushed a different commit to `srv1`'s `main` after your clone. What would `git push` from `ws1` do, and why can't it simply move `main` to your commit?
2. `/root/adminscripts` on `srv1` and the bare repository are now two copies that can drift apart. How would you arrange things so that the scripts the server runs always match `main`?
3. Anyone with the key can push to this repository, and nobody reads a change before it lands. `gitops-primer`, in the Automation course, puts every change through a pull request that someone else approves. Which of today's changes would you have wanted a second person to read?

## Reference

- [Pro Git, §1.3 What is Git?](https://git-scm.com/book/en/v2/Getting-Started-What-is-Git%3F): snapshots, SHA-1 checksums, the three states and the working tree, staging area and `.git` directory (Concepts, Part 1)
- [Pro Git, §2.2 Recording Changes to the Repository](https://git-scm.com/book/en/v2/Git-Basics-Recording-Changes-to-the-Repository): `git status`, `git add`, `.gitignore`, `git diff` and `--staged`, `git commit -a` (Parts 1, 2)
- [Pro Git, §10.2 Git Objects](https://git-scm.com/book/en/v2/Git-Internals-Git-Objects): blobs, trees, commits, SHA-1 names and `git cat-file`, `git hash-object` (Concepts, Part 2)
- [Pro Git, §3.1 Branches in a Nutshell](https://git-scm.com/book/en/v2/Git-Branching-Branches-in-a-Nutshell) and [§3.2 Basic Branching and Merging](https://git-scm.com/book/en/v2/Git-Branching-Basic-Branching-and-Merging): branches as pointers, `HEAD`, fast-forward and merge commits (Part 3)
- [Pro Git, §4.1 The Protocols](https://git-scm.com/book/en/v2/Git-on-the-Server-The-Protocols), [§4.2 Getting Git on a Server](https://git-scm.com/book/en/v2/Git-on-the-Server-Getting-Git-on-a-Server) and [§4.4 Setting Up the Server](https://git-scm.com/book/en/v2/Git-on-the-Server-Setting-Up-the-Server): the SSH protocol, `git clone --bare`, the `git` account, `authorized_keys` and `git-shell` (Part 4, Security lens)
- [Pro Git, §10.6 Transfer Protocols](https://git-scm.com/book/en/v2/Git-Internals-Transfer-Protocols): `git-upload-pack`, `git-receive-pack` and packfiles over SSH (Part 4 card)
- [git-init(1)](https://git-scm.com/docs/git-init): `-b`/`--initial-branch` (Part 1)
- [git-config(1)](https://git-scm.com/docs/git-config): `user.name`, `user.email`, `--global`, `--list`, `safe.directory` and `receive.denyCurrentBranch` (Parts 1, 4)
- [gitignore(5)](https://git-scm.com/docs/gitignore) and [git-check-ignore(1)](https://git-scm.com/docs/git-check-ignore): patterns and why a file is ignored (Part 1)
- [git-status(1)](https://git-scm.com/docs/git-status): the two columns of `--short` (Parts 1, 2)
- [git-diff(1)](https://git-scm.com/docs/git-diff): working tree against index, `--staged`/`--cached`, against a commit, `--stat`, and how to read a diff (Part 2)
- [git-cat-file(1)](https://git-scm.com/docs/git-cat-file), [git-hash-object(1)](https://git-scm.com/docs/git-hash-object) and [gitrevisions(7)](https://git-scm.com/docs/gitrevisions): printing and naming objects, `HEAD^{tree}` (Part 2)
- [git-switch(1)](https://git-scm.com/docs/git-switch), [git-merge(1)](https://git-scm.com/docs/git-merge), [git-branch(1)](https://git-scm.com/docs/git-branch) and [git-log(1)](https://git-scm.com/docs/git-log): `-c`, fast-forward, `-d`, `--oneline`, `--decorate`, `--all` (Part 3)
- [git(1)](https://git-scm.com/docs/git): `-C PATH` (Part 4)
- [git-commit(1)](https://git-scm.com/docs/git-commit): `-m`, `-a`, `-S`, and the internal date format of seconds since 1970 (Parts 1, 2, 4, Security lens)
- [git-clone(1)](https://git-scm.com/docs/git-clone) and [git-push(1)](https://git-scm.com/docs/git-push): `--bare`, the section `GIT URLS` forms, `origin`, the push output, and why a push is refused when it isn't a fast-forward (Part 4)
- [GNU sed manual, The "s" Command](https://www.gnu.org/software/sed/manual/sed.html#The-_0022s_0022-Command): `s/old/new/`, `-i`, other separators (Parts 2, 4)
- [GNU Coreutils manual, chown invocation](https://www.gnu.org/software/coreutils/manual/html_node/chown-invocation.html): `-R` (Part 4)
- [sudo(8)](https://manpages.debian.org/trixie/sudo/sudo.8.en.html): `-u USER` (Part 4)
- [ssh(1)](https://man7.org/linux/man-pages/man1/ssh.1.html), [sshd(8)](https://man7.org/linux/man-pages/man8/sshd.8.html) and [ssh-keygen(1)](https://man7.org/linux/man-pages/man1/ssh-keygen.1.html): host key checking, `known_hosts`, `authorized_keys`, `-l` and `-f` (Part 4)
- [Pro Git, §1.1 About Version Control](https://git-scm.com/book/en/v2/Getting-Started-About-Version-Control): dated copies, local, central and distributed systems (Introduction, Concepts)
- [Pro Git, §1.6 First-Time Git Setup](https://git-scm.com/book/en/v2/Getting-Started-First-Time-Git-Setup): the name and email are baked into every commit (Part 1)
- [Pro Git, §1.2 A Short History of Git](https://git-scm.com/book/en/v2/Getting-Started-A-Short-History-of-Git): BitKeeper, 2005, the design goals (Introduction, Concepts)
- [GitHub Blog, "Git turns 20: A Q&A with Linus Torvalds"](https://github.blog/open-source/git/git-turns-20-a-qa-with-linus-torvalds/): the first commit on 7 April 2005; hashes meant for finding corruption (Introduction, Concepts)
- [LWN.net, "The guts of git", 12 April 2005](https://lwn.net/Articles/131657/): whole files stored, disk space considered cheap (Concepts)
- [Pro Git, §10.4 Packfiles](https://git-scm.com/book/en/v2/Git-Internals-Packfiles): similar versions stored as differences (Concepts)
- [README of Git's first commit](https://raw.githubusercontent.com/git/git/e83c5163316f89bfbde7d9ab23ca2e25604af290/README): one commit's name fixes the whole history; trust has to come from outside (Concepts)
- [Pro Git, §2.6 Tagging](https://git-scm.com/book/en/v2/Git-Basics-Tagging): annotated tags stored as full objects (Concepts)
- [Git, hash function transition](https://git-scm.com/docs/hash-function-transition): the 2017 SHA-1 collision, the hardened SHA-1 since 2.13.0, the move to a stronger hash (Concepts)
- [gitfaq(7)](https://git-scm.com/docs/gitfaq): ignore rules and files that are already tracked (Part 1)
- [Git 2.23 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/2.23.0.adoc): why switch and restore were split from checkout (Part 3)
- [GitHub Blog, "Git security vulnerability announced", 12 April 2022](https://github.blog/open-source/git/git-security-vulnerability-announced/): Common Vulnerabilities and Exposures (CVE) entry CVE-2022-24765, the origin of the ownership check (Part 4 and its fold)
- [RFC 4251 §4.1, The Secure Shell Protocol Architecture: Host Keys](https://www.rfc-editor.org/rfc/rfc4251.html#section-4.1): trusting a host key on first contact, checking a fingerprint another way (Part 4)
