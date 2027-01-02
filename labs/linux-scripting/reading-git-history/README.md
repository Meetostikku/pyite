# Git beyond the basics: tags, stash, conflicts, rebase and undo

## Introduction

**What this lesson is about, and the problem it solves.** Most Git commands you meet after the first week do one of two things. They **add** commits, or they **move pointers** between commits. A tag is a pointer that never moves. A merge adds a commit with two parents. A rebase copies commits and moves a branch onto the copies. A reset moves a branch backwards. A revert adds a commit that undoes another one.

Once you see the history as a picture of commits with pointers on them, these commands stop being magic words. You can predict what each one will do, and you can tell when one of them is about to lose work. The last tool in this lesson, the **reflog**, is the record of where the pointers used to be. It is why a commit is almost never truly lost.

**The story so far.** `bash-git` tells why Git was written: for the Linux kernel, in 2005, after the free use of BitKeeper ended ([Pro Git §1.2](https://git-scm.com/book/en/v2/Getting-Started-A-Short-History-of-Git)), with every clone holding the full history ([Pro Git §1.1](https://git-scm.com/book/en/v2/Getting-Started-About-Version-Control)). This lesson picks up from the commits, branches and push that lab made.

**Why Git gives you so many ways to rearrange things.** Two groups want different things from a history. Pro Git sets out both sides. For one, the history records what actually happened, and changing it is close to lying. For the other, it is the story of how the project was made, and you wouldn't publish the first draft of a book ([Pro Git §3.6](https://git-scm.com/book/en/v2/Git-Branching-Rebasing)).

Git doesn't choose. It gives you tools for both, and leaves your team to agree on when each is allowed. Most of the trouble in this lesson comes from two people who never had that conversation.

**Where this lesson fits.** This reading follows `bash-git` and comes before `bash-troubleshooting`, the module's last lab.

## Before you start

Do `bash-git` first. There you made a repository, committed through the staging area, read `git status` and `git diff`, merged a branch by fast-forward and pushed to a shared repository over the Secure Shell (SSH). This lesson builds on that and doesn't repeat it. `bash-primer` explains how the shell runs the commands shown here.

This is a reading, not a lab. Nothing here needs a special kernel: you can try every command in a scratch repository on any machine with Git, or on `srv1` in `bash-git` once you have finished its tasks (use a new folder, not `/root/adminscripts`, so the lab's checks still pass). The pictures use the example histories of the Pro Git book and the Git manual pages, with their names and outputs, so you can read the same story there.

## Concepts for this lesson

- **Commit**: a snapshot of every tracked file, with an author, a message and a pointer to its **parent**, the commit before it (`bash-git`).
- **Branch**: a movable pointer to one commit. Committing moves the branch you are on forward.
- **HEAD**: the pointer that says where you are. Normally it names a branch.
- **Index** (the staging area): the next commit, as you are assembling it.
- **Reachable**: a commit is reachable if you can get to it from a branch, a tag or HEAD by following parents. Unreachable commits are eventually deleted.
- **Tag**: a fixed name for one commit, usually a release.
- **Stash**: a stack where Git keeps unfinished changes so you can come back to them.
- **Conflict**: what a merge or rebase stops on when both sides changed the same lines.
- **Rebase**: replaying a branch's commits on top of another commit.
- **Reflog**: the local record of every position a branch or HEAD has had.

## Commits, branches and HEAD: the model under every command

**The plain idea.** Picture the history as beads on strings. Each bead is a commit, and each bead is tied to the one before it. A branch is a sticky note stuck on one bead. HEAD is your finger, pointing at the note you are working from. When you commit, Git adds a new bead after the one under the note and moves the note onto it. The analogy stops in one place: a bead can have two strings coming in, which is what a merge commit is.

Pro Git spells it out. A commit object points at a snapshot and at "the commit or commits that directly came before this commit": none for the first commit, one for a normal commit, more for a merge. "A branch in Git is simply a lightweight movable pointer to one of these commits." HEAD is "a pointer to the local branch you're currently on."

Three places hold content, and every command in this lesson moves content between them or moves a pointer:

```mermaid
flowchart TD
  WT["working tree<br/>the files you edit"] -->|git add| IX["index<br/>the next commit"]
  IX -->|git commit| RP["repository<br/>commits, branches, tags"]
  IX -->|"git restore file"| WT
  RP -->|"git restore --staged file"| IX
  RP -->|"git reset, git switch"| WT
```

The idea that explains most surprises is **reachability**. Git keeps a commit as long as some pointer leads to it. When nothing does, the commit is still in the repository for a while, but no `git log` shows it, and garbage collection (Git's cleaning step) removes it eventually.

**Why Git doesn't delete at once.** Nearly everything you do in Git only *adds* data ([Pro Git §1.3](https://git-scm.com/book/en/v2/Getting-Started-What-is-Git%3F)). Deleting a branch removes a small pointer file, and the commits it led to stay where they were. This is what makes mistakes cheap to repair.

The cost is untidiness: old objects gather, so Git needs a cleaning step. That step is deliberately slow to act. By default it removes only unreferenced objects that are more than two weeks old ([git-gc(1)](https://git-scm.com/docs/git-gc)).

The clearest way to see this is **detached HEAD**. Normally HEAD names a branch. If you check out a tag or a commit, HEAD points at the commit itself.

**Why would you want to be detached?** To look around. You may want to run last month's version of a script, or test whether an old release had the same fault. You don't want to move any branch while you do it. Being detached is therefore a normal state, not an error, in spite of the alarming name. It becomes a problem only when you start *committing* there and then walk away.

The `git checkout` manual page walks through what happens next, with commits named `a` to `f`:

```show
title: "Detached HEAD: commits that no branch holds"
text: "The git checkout manual's own example. Watch what holds e and f, and what holds them after the switch back."
simplifies: "Commit names a to f are the manual's placeholders, not real commit IDs. The steps that edit and add files are left out."
scene:
  type: tree
  layout: graph
  from: "git-checkout(1), section DETACHED HEAD, git-scm.com/docs/git-checkout"
  rows: [master, detached]
  pins: {HEAD: muted, master: info, v2.0: ok, foo: warn}
  nodes:
    - {id: a, row: master, label: a}
    - {id: b, row: master, parents: [a], label: b}
    - {id: c, row: master, parents: [b], label: c}
    - {id: d, row: master, parents: [c], label: d, hidden: true}
    - {id: e, row: detached, parents: [b], label: e, hidden: true}
    - {id: f, row: detached, parents: [e], label: f, hidden: true}
start: {pins: {master: c, HEAD: c, v2.0: b}}
simulate:
  - caption: "HEAD names the branch master. A commit makes d, with parent c, and moves master onto it. HEAD follows, because it names master."
    add: [d]
    pins: {master: d, HEAD: d}
  - caption: "git checkout v2.0 moves HEAD onto commit b itself, not onto a branch. This is detached HEAD."
    pins: {HEAD: b}
    mark: {b: {text: detached HEAD, tone: warn}}
  - caption: "Two commits now make e, then f. No branch moves: only HEAD points at f."
    add: [e, f]
    pins: {HEAD: f}
    mark: {b: null}
  - caption: "git checkout master moves HEAD back to master. Nothing refers to e or f any more, so garbage collection will delete them in time."
    pins: {HEAD: d}
    mark: {e: {text: unreachable, tone: bad}, f: {text: unreachable, tone: bad}}
  - caption: "The manual's rescue: find f's name with git reflog, then point a branch at it with git branch foo f. Both commits are reachable again."
    pins: {foo: f}
    mark: {e: null, f: {text: kept by foo, tone: ok}}
```

```quiz
question: "You check out an old tag to test something, make one commit, then switch back to main. Where is that commit now?"
choices:
  - text: "Still in the repository, but no branch or tag reaches it, so only its name (from the reflog) gets you back to it"
    correct: true
    why: "In detached HEAD only HEAD pointed at the commit. Switching away left nothing pointing at it, so Git keeps it only until garbage collection."
  - text: "On the tag: the tag moved forward to the new commit"
    why: "Tags never move by themselves. Pro Git: the tag stays the same, and the new commit belongs to no branch."
  - text: "On main, because main is where you switched back to"
    why: "main never pointed at it. Switching only moves HEAD; it doesn't carry commits along."
```

## Tags: names that stay put

**The plain idea.** A branch is a bookmark that moves as you read on. A tag is a bookmark you glue down: "this is exactly what we shipped as version 1.4." Six months later, `v1.4` still names the same commit.

**What a tag is for in an administrator's life.** At three in the morning, "which version is on the server?" needs an answer you can say over the telephone. A 40-character commit name is exact, but nobody can read it aloud. A tag gives it a short name that people can use, and one that doesn't move when the next change lands.

Git has two kinds. A **lightweight tag** is just a name for a commit; Pro Git calls it "very much like a branch that doesn't change." An **annotated tag** is a full object in the repository: it holds the tagger's name, email and date, and a message, and it can be cryptographically signed. The `git tag` manual says annotated tags "are meant for release while lightweight tags are meant for private or temporary object labels." Some commands, such as `git describe`, ignore lightweight tags by default.

```text
git tag -a v1.4 -m "my version 1.4"
git tag v1.4-lw
git tag -a v1.2 9fceb02
```

| Part | Means |
|---|---|
| `-a` | make an annotated tag object |
| `v1.4`, `v1.4-lw`, `v1.2` | the tag's name |
| `-m "my version 1.4"` | the tag's message; without it Git opens your editor |
| no `-a` or `-m` | the second line makes a lightweight tag |
| `9fceb02` | tag this older commit (a prefix of its ID is enough) instead of the current one |

`git show v1.4` prints the tagger, the date and the message, then the commit. For a lightweight tag it prints only the commit.

**Why have two kinds?** Because they answer different questions. A lightweight tag says *where*, and costs nothing. An annotated tag also says *who, when and why*, and it can carry a signature. The README file of the first Git commit already explains why a signature on one name is enough: the name of a commit fixes the whole history behind it, so signing that name vouches for all of it ([Git, first README](https://raw.githubusercontent.com/git/git/e83c5163316f89bfbde7d9ab23ca2e25604af290/README)).

**Tags need their own push.** Pro Git: "By default, the `git push` command doesn't transfer tags to remote servers." A colleague cloning the shared repository won't see `v1.4` until you send it:

| Command | Sends |
|---|---|
| `git push origin v1.4` | that one tag |
| `git push origin --tags` | every tag, lightweight and annotated |
| `git push origin --follow-tags` | the branches you push, plus annotated tags on commits you push |
| `git push origin --delete v1.4` | deletes the tag on the server; `git tag -d v1.4` deletes only your copy |

**Don't move a published tag.** `git tag -f` replaces a tag locally. Once others have fetched it, though, the manual's advice is blunt: "Just admit you screwed up, and use a different name." Otherwise two people both have "version X", with different contents. Tag `v1.4.1` instead.

**Why Git won't fix it for you.** You might expect the next fetch to correct everyone's copy. The manual says Git does not, and should not, change tags behind users' backs ([git-tag(1)](https://git-scm.com/docs/git-tag)). If it did, a tag would prove nothing, because the version you checked yesterday could be something else today. The strictness is the whole value of a tag. You pay for it once in a while, with a version number you would rather have skipped.

```quiz
question: "Release notes say a bug was fixed in v2.3. A colleague's clone of the shared repository has no v2.3 tag, though the commit is there. What most likely happened?"
choices:
  - text: "The tag was made locally and the branch was pushed, but the tag was never pushed"
    correct: true
    why: "git push sends branches; tags travel only when named, or with --tags or --follow-tags."
  - text: "It was a lightweight tag, and lightweight tags can't be pushed"
    why: "Both kinds can be pushed; git push --tags sends both. Only --follow-tags skips lightweight ones."
  - text: "Tags expire when the commit gets older than the reflog's limit"
    why: "Tags are permanent pointers and keep their commit reachable; the reflog's expiry doesn't touch them."
```

## The stash: a shelf for unfinished work

**The plain idea.** You are halfway through a change when a colleague asks for an urgent fix on another branch. Your work isn't ready to commit, and Git won't let a switch overwrite it. The stash is a shelf: you put the half-done work on it, your folder goes back to the last commit, and later you take the work back down. The analogy stops at one point: the shelf only takes what Git already tracks, unless you ask for more.

Pro Git: stashing takes "your modified tracked files and staged changes" and saves them "on a stack of unfinished changes that you can reapply at any time (even on a different branch)." The working tree then matches HEAD again.

**What a stash really is.** Git didn't invent a new kind of storage for this. An entry is an ordinary commit. Its first parent is the commit you were on, and a second parent records what was in the index ([git-stash(1)](https://git-scm.com/docs/git-stash)).

That is why you can apply it on a different branch, and why it can hit a conflict just like a merge: applying it *is* a kind of merge.

**When not to use it.** A stash lives in your clone only, its default label says little, and nothing reminds you that it is there. For a break of ten minutes it is ideal. For anything you might return to next week, a commit on a branch of its own is safer: it has a name and a message, and it can be pushed.

Untracked files, the ones you never added, are **not** stashed by default. They stay in the folder and travel with you to the other branch. Add `-u` (`--include-untracked`) to stash them too; `-a` (`--all`) also takes ignored files.

<details class="deeper"><summary>Going deeper: when the stash arrived</summary>

The command arrived in Git 1.5.3, whose notes describe it as a quick way to save work in progress and replay it later ([Git 1.5.3 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/1.5.3.adoc)).

</details>

```text
git stash push -u -m "half-done disk alert"
git stash list
git stash pop
```

| Part | Means |
|---|---|
| `push` | save the changes and clean the working tree (plain `git stash` does the same) |
| `-u` | include untracked files; they are stashed, then removed from the folder |
| `-m "…"` | a message to recognize the entry by; the default is "WIP on" and the branch, short for work in progress (WIP) |
| `list` | show the stack, newest first |
| `pop` | apply the newest entry and drop it from the stack |

Pro Git shows a list with three entries:

```text
stash@{0}: WIP on master: 049d078 Create index file
stash@{1}: WIP on master: c264051 Revert "Add file_size"
stash@{2}: WIP on master: 21d80a5 Add number to log
```

Read one line left to right. `stash@{0}` is the entry's name: 0 is the newest, 1 the one before. "WIP on master" says which branch you were on. `049d078 Create index file` is the commit you were on when you stashed, by short ID and message.

| Command | Does |
|---|---|
| `git stash apply stash@{2}` | apply that entry, and keep it on the stack |
| `git stash apply --index` | also restore what was staged; without it, everything comes back unstaged |
| `git stash drop stash@{1}` | remove one entry |
| `git stash show -p stash@{1}` | show an entry's changes as a diff |
| `git stash branch fix-alert` | make a branch at the commit you stashed from and apply the entry there |

Two details catch people out. If `pop` hits a conflict, the entry stays on the stack, and you drop it yourself after resolving it. And a dropped entry "cannot be recovered through the normal safety mechanisms," the manual warns. It gives a `git fsck` recipe for finding it, but treat `drop` as final.

```quiz
question: "You run git stash, switch branches, and a new script you hadn't added yet is still sitting in the folder. Why?"
choices:
  - text: "A plain stash saves only tracked changes; an untracked file needs git stash -u"
    correct: true
    why: "Git had never been told about the file, so stash left it in place, and it followed you to the other branch."
  - text: "The stash failed, and Git kept every change in the folder"
    why: "Your tracked edits did go on the stack and the tracked files were reset; only the untracked file stayed."
  - text: "Stash keeps the newest file in the folder as a preview of stash@{0}"
    why: "There is no preview: stash puts saved changes on the stack and cleans the working tree."
```

## Merging, and a conflict step by step

**The plain idea.** Two people edit copies of the same document. If they changed different paragraphs, combining them is mechanical. If they both rewrote the same sentence, someone has to read both and decide. Git does the mechanical part and stops at the sentence.

`bash-git` showed the easy case. When the branch you merge is directly ahead of yours, Git just moves your branch forward: a **fast-forward**, with no new commit. When both branches have new commits, Git makes a **three-way merge**. It compares the two branch tips with their **common ancestor**, the last commit both share. A change on only one side is taken as is. A change on both sides to the same lines is a **conflict**.

**Why the common ancestor matters so much.** Suppose your copy says 90 and your colleague's says 80. With only those two, no one can tell who changed what. Add the original. If it said 90, your colleague made a change and you didn't, so the answer is 80. If it said 70, you both changed it, and only a person can decide. The third version is what turns most merges into a job for a machine.

<details class="deeper"><summary>Going deeper: the merge strategy, and when there are two ancestors</summary>

Branches that have merged with each other before can have more than one common ancestor. Git's default strategy, called ort, first merges those ancestors into one, and uses the result as the base. The manual reports that this gave fewer conflicts, with no wrong merges, when it was tried on real merges from the Linux kernel's history. It also explains the name: "Ostensibly Recursive's Twin", because ort replaced an earlier strategy called recursive ([git-merge(1)](https://git-scm.com/docs/git-merge)).

</details>

Pro Git's story uses a branch `iss53` for a new footer and an urgent `hotfix` from `master`. The commit names `C2` to `C6` below are placeholders for the book's commits.

```show
title: "A hotfix, a feature, and the merge that conflicts"
text: "Pro Git's branching story. Watch which merge needs a new commit, and why one of them stops."
simplifies: "C2 to C6 are placeholder names for the book's commits, not real IDs; earlier commits are left out. The book's three-way merge succeeds; its conflict example assumes both sides changed the same lines of index.html, as drawn here."
scene:
  type: tree
  layout: graph
  from: "Pro Git 2nd ed., 3.2 Basic Branching and Merging (git-scm.com/book)"
  rows: [master, hotfix, iss53]
  pins: {HEAD: muted, master: info, hotfix: warn, iss53: ok}
  nodes:
    - {id: C2, row: master, label: C2}
    - {id: C3, row: iss53, parents: [C2], label: "new footer [issue 53]", hidden: true}
    - {id: C4, row: hotfix, parents: [C2], label: Fix broken email address, hidden: true}
    - {id: C5, row: iss53, parents: [C3], label: Finish the new footer, hidden: true}
    - {id: C6, row: master, parents: [C4, C5], label: "Merge branch 'iss53'", hidden: true}
start: {pins: {master: C2, HEAD: C2}}
simulate:
  - caption: "git checkout -b iss53, then a commit: C3 starts the footer. Only iss53 moves; master stays on C2."
    add: [C3]
    pins: {iss53: C3, HEAD: C3}
  - caption: "An urgent bug. Back on master, a branch hotfix gets C4, the email fix. iss53's unfinished work is untouched."
    add: [C4]
    pins: {hotfix: C4, HEAD: C4}
  - caption: "On master, git merge hotfix. C4 is directly ahead of C2, so Git moves master forward: Fast-forward, no new commit. hotfix is deleted."
    pins: {master: C4, hotfix: null}
  - caption: "Back on iss53, C5 finishes the footer. Now master and iss53 have both moved on since C2: they have diverged."
    add: [C5]
    pins: {iss53: C5, HEAD: C5}
  - caption: "On master, git merge iss53 compares C4 and C5 with their common ancestor C2. Both changed the footer lines of index.html: CONFLICT. Git stops and makes no commit."
    pins: {HEAD: C4}
    mark: {C2: {text: common ancestor, tone: info}, C4: {text: changed footer, tone: bad}, C5: {text: changed footer, tone: bad}}
  - caption: "A person edits index.html into its right form, runs git add index.html and git commit. C6 has two parents, C4 and C5, and master moves onto it."
    add: [C6]
    pins: {master: C6, HEAD: C6}
    mark: {C2: null, C4: null, C5: null, C6: {text: two parents, tone: ok}}
```

Here is what Git prints when the merge stops, from Pro Git:

```text
Auto-merging index.html
CONFLICT (content): Merge conflict in index.html
Automatic merge failed; fix conflicts and then commit the result.
```

`CONFLICT (content)` means the file's contents clashed. `git status` then lists the file under "Unmerged paths" as `both modified: index.html`, with the hint `use "git add <file>..." to mark resolution`.

Inside the file, Git has written both versions between markers. Pro Git's example:

```text
<<<<<<< HEAD:index.html
<div id="footer">contact : email.support@github.com</div>
=======
<div id="footer">
 please contact us at support@github.com
</div>
>>>>>>> iss53:index.html
```

| Line | Means |
|---|---|
| `<<<<<<< HEAD:index.html` | start of the conflict; what follows is your side, the branch HEAD is on (`master`), in `index.html` |
| the line after it | master's version of the footer |
| `=======` | the divider between the two sides |
| the three lines after it | `iss53`'s version |
| `>>>>>>> iss53:index.html` | end of the conflict; the other side came from `iss53` |

Everything outside the markers merged cleanly. To resolve, you edit the block into what the file should say. That may be one side, the other, or a mix, and you delete all three marker lines. Pro Git's resolution keeps iss53's wording and master's fixed address. Then `git add index.html` marks it resolved, and `git commit` finishes the merge with a ready-made message, "Merge branch 'iss53'".

**What Git can't see.** Git compares lines of text. It doesn't know what they mean. Suppose you rename a function in one file, while a colleague adds a new call to the old name in another. No line was changed twice, so Git merges both without a word, and the script is broken. "Merged cleanly" means that the text fits together. Only running the script tells you whether it works.

Two safety checks help. `git diff --check` reports a "leftover conflict marker" if you missed one. And if the conflict is more than you want to deal with now, `git merge --abort` tries to put everything back as it was before the merge. The manual adds a warning: if you had uncommitted changes when the merge started, `--abort` can't always rebuild them. Commit or stash before you merge.

The same story, run for real in a throwaway PYITE lab container: two branches change the same line of a small configuration file, and the merge stops.

```show
title: A real conflict, read and undone
text: Step through one merge conflict in a scratch repository. Ana moved SSH to port 2222 on a branch and to 22022 on main.
simplifies: "A one-line file in a scratch repository; the setup commits are left out. The commit IDs are the run's own."
scene:
  type: terminal
  host: "ana@container: /tmp/r"
  prompt: "$"
  from: "throwaway docker run --rm pyite/linux:latest, git 2.47.3"
simulate:
  - caption: "git merge ops tries to bring the branch in. Both sides changed the same line, so Git stops and says which file needs a decision. The exit status is 1."
    run:
      cmd: git merge ops
      out: |
        Auto-merging sshd.conf
        CONFLICT (content): Merge conflict in sshd.conf
        Automatic merge failed; fix conflicts and then commit the result.
      hl: {"CONFLICT (content): Merge conflict in sshd.conf": bad}
  - caption: "The file now holds both versions. Above the ======= line is HEAD, main's port 22022; below it is the ops branch's 2222. You edit it down to the line you want."
    run:
      cmd: cat sshd.conf
      out: |
        <<<<<<< HEAD
        port 22022
        =======
        port 2222
        >>>>>>> ops
      hl: {"<<<<<<< HEAD": info, ">>>>>>> ops": info}
  - caption: "git status --short marks it UU: unmerged, changed on both sides. Until you git add the fixed file and commit, the merge is in progress."
    run:
      cmd: git status --short
      out: UU sshd.conf
      hl: {"UU": warn}
  - caption: "Ana decides to talk to her colleague first. git merge --abort puts everything back; the graph shows the two commits still apart, each on its own branch."
    run:
      cmd: git merge --abort; git log --oneline --graph --all
      out: |
        * 2e27da8 Move SSH to 22022
        | * 240c597 Move SSH to 2222
        |/
        * dbb9018 Base config
      hl: {"2e27da8": info, "240c597": info}
  - caption: "In the end nothing was lost: the merge never happened, and both changes are still there to decide on."
    run:
      hl: {"dbb9018 Base config": ok}
```

<details class="deeper"><summary>Going deeper: the base version, and the index's three stages</summary>

By default the markers show only the two sides. With `git config merge.conflictStyle diff3`, Git adds a third section between `|||||||` and `=======`: the common ancestor's version. Seeing the base often tells you what each side meant to change, not just what it ended up with. The `gitmergeconflicts` manual page has an example.

During a conflict the index holds three versions of the file, called stages. Stage 1 is the common ancestor ("base"), stage 2 is yours ("ours", HEAD), stage 3 is the other branch's ("theirs"). `git show :1:index.html`, `:2:` and `:3:` print each one. `git log --merge -p index.html` lists the commits on both sides that touched the file.

</details>

```quiz
question: "A merge stops with a conflict in one file. You fix the text and delete the markers, then run git commit, and Git refuses. What is missing?"
choices:
  - text: "git add on the file, which is how you tell Git the conflict is resolved"
    correct: true
    why: "Git doesn't read the file to decide; staging it moves it out of Unmerged paths, and then the commit can finish the merge."
  - text: "A merge tool: Git only accepts a resolution made with git mergetool"
    why: "git mergetool is optional. Pro Git: when you say the merge worked, it stages the file for you, which is the same git add."
  - text: "A second git merge, so Git can check the fix"
    why: "The merge is already in progress; running it again doesn't resolve anything."
```

## Rebase: replaying commits onto a new base

**The plain idea.** Instead of tying two strings of beads together with a knot (a merge commit), you cut your beads off and thread copies of them onto the end of the other string. The result is one straight line, as if you had started your work later. The copies look the same, but they are new beads.

**What you gain, and what you give up.** The gain is a history that reads as one line, so finding which change broke something is easier. What you give up is a piece of the truth. The copies were never tested where they now stand, because their surroundings have changed. The Linux kernel's guide for maintainers warns about exactly this: a moved series should be treated like new code, and tested again from the start ([Linux kernel, Rebasing and merging](https://docs.kernel.org/maintainer/rebasing-and-merging.html)).

Pro Git's example has `master` at `C3` and a branch `experiment` with one commit, `C4`. Both grew from `C2`. A merge would make a merge commit; a rebase does this instead. The book describes the mechanism: Git goes to the common ancestor, gets "the diff introduced by each commit of the branch you're on," saves those diffs, resets the branch to the commit you rebase onto, "and finally applying each change in turn."

```show
title: "git rebase master: the same change, a new commit"
text: "Pro Git's basic rebase. Watch C4: its change survives, but the commit itself is left behind."
simplifies: "C2, C3, C4 and C4′ are the book's placeholder names, not real IDs, and earlier commits are left out. The diffs Git saves in between are not drawn."
scene:
  type: tree
  layout: graph
  from: "Pro Git 2nd ed., 3.6 Rebasing, The Basic Rebase (git-scm.com/book)"
  rows: [master, experiment]
  pins: {HEAD: muted, master: info, experiment: ok}
  nodes:
    - {id: C2, row: master, label: C2}
    - {id: C3, row: master, parents: [C2], label: C3}
    - {id: C4, row: experiment, parents: [C2], label: C4}
    - {id: C4p, row: experiment, parents: [C3], label: "C4′ (C4 replayed)", hidden: true}
start: {pins: {master: C3, experiment: C4, HEAD: C3}}
simulate:
  - caption: "git checkout experiment. master and experiment have diverged since C2."
    pins: {HEAD: C4}
  - caption: "git rebase master. Git finds the common ancestor, C2, and saves the change C4 introduced."
    mark: {C2: {text: common ancestor, tone: info}, C4: {text: change saved, tone: info}}
  - caption: "It resets experiment to C3 and applies the saved change: a new commit C4′. Same change, new parent, so a new commit ID. experiment now points at the copy."
    add: [C4p]
    pins: {experiment: C4p, HEAD: C4p}
    mark: {C2: null, C4: {text: abandoned, tone: muted}, C4p: {text: new ID, tone: warn}}
  - caption: "git checkout master, git merge experiment: C4′ is directly ahead of C3, so master fast-forwards. One straight line; C4′'s snapshot equals what a merge commit would have held."
    pins: {master: C4p}
  - caption: "C4 still exists, reachable from nothing. Harmless here. But had C4 been pushed and a colleague built on it, their work would rest on a commit that is no longer in the history."
    mark: {C4: {text: unreachable, tone: bad}}
```

Because the parent is part of what a commit's ID is computed from (`bash-git`), a replayed commit always gets a new ID. That is what "rebase rewrites history" means: the old commits are abandoned and new ones, "similar but different," take their place.

**The golden rule.** Pro Git puts it in bold: "Do not rebase commits that exist outside your repository and that people may have based work on." If you rebase commits a colleague already has, you must force the push (the server refuses an update that isn't a fast-forward), and their next pull brings the old commits back next to your copies.

They see duplicate commits with the same author, date and message. The book's summary is the rule to keep: "rebase local changes before pushing to clean up your work, but never rebase anything that you've pushed somewhere."

**Where even the kernel bends it.** The kernel's guide says that history you have shown to the world should usually not be changed, because others may have built on it. It then allows exceptions. Some branches are rebased often, by design, and everyone knows not to build on them ([Linux kernel, Rebasing and merging](https://docs.kernel.org/maintainer/rebasing-and-merging.html)). So the real rule is about promises. Rewriting is safe where nobody relies on the old commits, and it is harmful wherever someone does.

**When the replay conflicts.** Each replayed commit can conflict, just like a merge. The `git rebase` manual says it "will stop at the first problematic commit and leave conflict markers." You resolve the file and `git add` it as before, then choose:

| Command | Does |
|---|---|
| `git rebase --continue` | go on with the next commit |
| `git rebase --skip` | drop the commit that conflicted and go on |
| `git rebase --abort` | stop and put the branch back where it was before the rebase |

Because each commit is replayed on its own, a long branch can stop on conflicts more than once.

**Interactive rebase, in outline.** `git rebase -i main` opens a to-do list, one line per commit, which you edit before Git replays it. The manual's example:

```text
pick deadbee Implement feature XXX
fixup f1a5c00 Fix to feature XXX
exec make
pick c0ffeee The oneline of the next commit
edit deadbab The oneline of the commit after
```

Each line is an action, a short commit ID and the commit's subject. The actions are:

- `pick` keeps the commit.
- `reword` keeps it but lets you change the message.
- `edit` stops after it so you can amend it.
- `squash` folds it into the commit above and combines the messages; `fixup` does the same but drops this commit's message.
- `drop`, or deleting the line, leaves the commit out.
- `exec` runs a shell command at that point, here a build.

Interactive rebase is the tidy-up tool for commits you haven't pushed yet, and the golden rule applies to it too.

```quiz
question: "You rebased your local branch onto main and now git push is rejected. You had pushed the branch yesterday. What is going on?"
choices:
  - text: "The rebase made new commits; the server's branch still has the old ones, so your push isn't a fast-forward"
    correct: true
    why: "The server only accepts a push that extends its branch. Your new commits don't contain the old ones, so it refuses. Forcing it rewrites a shared branch."
  - text: "The rebase failed silently, so there is nothing new to push"
    why: "A finished rebase did change the branch; its commits have new IDs. That difference is exactly what the server sees."
  - text: "The server rejects rebased commits because it can tell they were rebased"
    why: "The server can't tell; it only checks whether the new tip descends from the old one."
```

## Undo: restore, reset and revert

**The plain idea.** "Undo" means different things depending on how far a change has gone. A typo you haven't saved into Git is erased from the page. A commit only you have can be torn out of the notebook. A commit your team already copied can't be torn out of their copies, so you write a correction on a new page. Git has one command for each: `git restore`, `git reset` and `git revert`. The `git` manual sums them up:

| Command | Is about |
|---|---|
| `git restore` | restoring files in the working tree (or the index) from the index or another commit; it "does not update your branch" |
| `git reset` | moving the tip of your branch, to add or remove commits; it "changes the commit history" |
| `git revert` | making a new commit that reverses the changes of other commits |

**Why three commands and not one.** Each one touches a different place: your files, your branch, or everybody's shared history. This lesson's own reading is that one command guessing which you meant would sometimes guess wrong, and with undo, a wrong guess loses work. The older checkout command did carry two of these jobs, which is why restore was split from it ([Git 2.23 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/2.23.0.adoc)).

Before you type an undo, ask one question: who already has the thing I want to undo?

```mermaid
flowchart TD
  Q1{"Is the change committed?"} -->|no, only edited| R1["git restore file"]
  Q1 -->|no, but staged| R2["git restore --staged file"]
  Q1 -->|yes| Q2{"Has anyone else got it?"}
  Q2 -->|no, only my clone| R3["git reset"]
  Q2 -->|yes, it is pushed| R4["git revert"]
```

**restore: files only.** `git restore disk-report` throws away your unstaged edits to that file and copies it back from the index. `git restore --staged disk-report` unstages it: the index gets HEAD's version, and your edits stay in the working tree. `--source=main~2` takes the file from another commit. Pro Git warns that the first form "is a dangerous command": the edits it discards were never in Git, so nothing can bring them back. `git restore` arrived in Git 2.23.0; older guides use `git checkout -- file` and `git reset HEAD file` for the same two jobs.

**reset: move the branch.** Pro Git 7.7 explains reset with three "trees": **HEAD** (the last commit, and the next commit's parent), the **index** (the proposed next commit) and the **working tree** (your sandbox). Reset works in up to three steps, and its mode says where to stop:

```show
title: "git reset HEAD~ in each mode"
text: "Pro Git's example: file.txt was committed three times, v1, v2, v3. Watch which tree goes back to v2 at each step, and which column says NO."
simplifies: "One file in three commits. The cheat-sheet rows are Pro Git's; its REF and HEAD codes are spelled out. Commands are shortened."
scene:
  type: table
  from: "Pro Git 2nd ed., 7.7 Reset Demystified, The Role of Reset and cheat sheet"
tables:
  "file.txt in each tree":
    columns: [tree, role, file.txt]
    rows:
      - [HEAD, "last commit, next parent", v3]
      - [index, proposed next commit, v3]
      - [working tree, sandbox, v3]
  "What each command changes":
    columns: [command, moves, index, working tree, "safe for your edits?"]
    rows: []
simulate:
  - caption: "Three commits; file.txt is v3 in all three trees, and git status is clean. Now git reset to HEAD~, the commit with v2."
  - caption: "Step 1: move the branch HEAD points to back one commit. --soft stops here. The last commit is undone, but its v3 content is still staged."
    tables:
      "file.txt in each tree": {set: [[HEAD, "last commit, next parent", v2]]}
      "What each command changes": {set: [["reset --soft", the branch, "no", "no", "yes"]]}
    mark: {"file.txt in each tree": {HEAD: warn}}
  - caption: "Step 2: make the index look like HEAD. --mixed, the default, stops here: commit undone and v3 unstaged, but still in the file you edit."
    tables:
      "file.txt in each tree": {set: [[index, proposed next commit, v2]]}
      "What each command changes": {set: [["reset (--mixed)", the branch, "yes", "no", "yes"]]}
    mark: {"file.txt in each tree": {index: warn}}
  - caption: "Step 3, only with --hard: make the working tree look like the index. v3 is gone from all three trees. Only the commit, found through the reflog, still holds it."
    tables:
      "file.txt in each tree": {set: [[working tree, sandbox, v2]]}
      "What each command changes": {set: [["reset --hard", the branch, "yes", "yes", "NO"]]}
    mark: {"file.txt in each tree": {working tree: bad}, "What each command changes": {"reset --hard": bad}}
  - caption: "Compare git checkout of a commit: it updates all three trees too, but moves HEAD itself, not the branch, and it checks first that no edit would be overwritten."
    tables: {"What each command changes": {set: [["checkout <commit>", HEAD itself, "yes", "yes", "yes"]]}}
  - caption: "With a file name, reset skips step 1 and only unstages that file. checkout with a file name overwrites your edits in it. Pro Git: where the last column says NO, think before you run it."
    tables: {"What each command changes": {set: [["reset <file>", nothing, "yes", "no", "yes"], ["checkout <commit> <file>", nothing, "yes", "yes", "NO"]]}}
    mark: {"What each command changes": {"checkout <commit> <file>": bad}}
```

Pro Git calls `--hard` "the only way to make the `reset` command dangerous, and one of the very few cases where Git will actually destroy data." The commits it moves away from are still recoverable; the uncommitted edits it overwrites are not. `--soft` has a handy use: `git reset --soft HEAD~2` followed by `git commit` squashes your last two commits into one. (The ~2 after a name means two commits back.)

**revert: undo by adding.** `git revert` takes a commit and records a new commit that applies the reverse of its change. Nothing is rewritten, so everyone who pulls simply gets one more commit. That makes it the safe undo for anything already shared, and it works on a protected branch that refuses force-pushes (`gitops-primer`). The working tree must be clean first. A merge commit needs `-m 1`, which tells Git which parent is the mainline; `gitops-reading-review` explains why a reverted merge can surprise you later.

**What it leaves behind.** The mistake stays in the history, and so does the correction. That can feel embarrassing, but it is useful: next year, someone who has the same clever idea will find out that it was tried and why it was taken back. Git's list of frequent questions recommends revert for a bug that has reached the main branch, for this reason ([gitfaq(7)](https://git-scm.com/docs/gitfaq)).

<details class="deeper"><summary>Going deeper: why a reverted merge won't merge again</summary>

A team merges a branch, finds a fault, and reverts the merge. They repair the branch and merge it a second time. Only the repairs arrive. The original work is missing.

Linus Torvalds explained it on the Git mailing list in 2008. A revert undoes the *data* a merge brought in, but it does nothing to the *history*. As far as Git can see, those commits are already merged, so it doesn't bring them again ([Git, "How to revert a faulty merge"](https://raw.githubusercontent.com/git/git/master/Documentation/howto/revert-a-faulty-merge.adoc)). If the team repaired the branch by adding commits to it, the way out is to revert the revert first, which puts the original changes back, and then to merge the branch.

</details>

```text
git revert 1a410ef
```

| Part | Means |
|---|---|
| `revert` | make a new commit that undoes the named commit's change |
| `1a410ef` | the commit to undo, by its ID; several commits or a range also work |

```quiz
question: "A teammate pushed a commit to main an hour ago that breaks the build. Others have already pulled it. What is the right undo?"
choices:
  - text: "git revert that commit, then push: a new commit that reverses it"
    correct: true
    why: "Revert adds to the history instead of rewriting it, so everyone's next pull just brings the fix."
  - text: "git reset --hard to the commit before it, then git push --force"
    why: "That rewrites shared history: everyone who pulled still has the bad commit, and their next pull tangles the two histories."
  - text: "git restore on the files the commit changed"
    why: "restore changes your working tree only; it doesn't record anything for the others."
```

## The reflog: Git's safety net

**The plain idea.** Your browser's history remembers every page you were on, even ones you can no longer reach by clicking. The reflog is that for Git. Every time HEAD or a branch moves, by commit, switch, reset, merge or rebase, Git writes down where it was. The analogy stops in one place: the reflog is only on your machine, so it records only what happened in your clone.

**Why it was added.** Without it, Git knew where each branch *is*, and had no idea where it *was*. One careless reset, and your only link to an hour of work was a 40-character name that you hadn't written down. Git now keeps the reflog by default in repositories with working files, gives HEAD a log of its own, and makes the cleaning step spare any commit the log still mentions ([Git 1.5.0 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/1.5.0.adoc)). That last part turns a diary into a safety net.

<details class="deeper"><summary>Going deeper: when the reflog arrived</summary>

It appeared in Git 1.4.0. Release 1.5.0 switched it on by default for repositories with working files, gave HEAD its own log, and protected the commits it mentions from cleaning ([Git 1.5.0 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/1.5.0.adoc)).

</details>

The `git reflog` manual: reflogs "record when the tips of branches and other references were updated in the local repository." `HEAD@{2}` means "where HEAD used to be two moves ago," and `main@{one.week.ago}` where main was a week ago. Pro Git adds that the data is kept in `.git/logs/`. Entries don't last forever. By default, entries that are still reachable expire after 90 days, and entries for commits that are no longer reachable after 30 days.

**Why two different limits.** The manual gives the numbers and not a reason. This lesson's own reading is that they balance usefulness against space. An entry whose commit is still part of a branch costs almost nothing to keep, because the commit is kept anyway. An entry for an abandoned commit is the only thing keeping that commit on disk, so it is let go sooner.

Pro Git's data recovery section shows the most common rescue. Someone hard-resets `master` two commits back and only then realizes they wanted those commits:

```show
title: "A hard reset, and the reflog that undoes it"
text: "Pro Git's recovery example, with its own commit IDs. Watch the reflog's second line: it still names the commit no branch reaches."
simplifies: "Pro Git's example repository and its short IDs. Only the first three reflog lines are shown, and the git log -g view is left out."
scene:
  - type: tree
    layout: graph
    from: "Pro Git 2nd ed., 10.7 Maintenance and Data Recovery, Data Recovery"
    rows: [master]
    pins: {HEAD: muted, master: info, recover-branch: ok}
    nodes:
      - {id: fdf4fc3, row: master, label: First commit}
      - {id: cac0cab, row: master, parents: [fdf4fc3], label: Second commit}
      - {id: 1a410ef, row: master, parents: [cac0cab], label: Third commit}
      - {id: 484a592, row: master, parents: [1a410ef], label: Create repo.rb}
      - {id: ab1afef, row: master, parents: [484a592], label: Modify repo.rb a bit}
  - type: table
    from: "Pro Git 2nd ed., 10.7 Maintenance and Data Recovery, git reflog output"
tables:
  "git reflog":
    columns: [entry, commit, what moved HEAD]
    rows: []
start: {pins: {master: ab1afef, HEAD: ab1afef}}
simulate:
  - caption: "Five commits; master and HEAD are on ab1afef."
  - caption: "git reset --hard 1a410ef. Git answers \"HEAD is now at 1a410ef Third commit\". git log shows three commits: no branch reaches the top two any more."
    pins: {master: 1a410ef, HEAD: 1a410ef}
    mark: {484a592: {text: unreachable, tone: bad}, ab1afef: {text: unreachable, tone: bad}}
  - caption: "git reflog lists where HEAD has been, newest first. HEAD@{0} is the reset itself; HEAD@{1}, one move ago, was ab1afef, the commit we lost."
    tables:
      "git reflog": {set: [["HEAD@{0}", 1a410ef, "reset: moving to 1a410ef"], ["HEAD@{1}", ab1afef, "commit: Modify repo.rb a bit"], ["HEAD@{2}", 484a592, "commit: Create repo.rb"]]}
    mark: {"git reflog": {"HEAD@{1}": ok}}
  - caption: "git branch recover-branch ab1afef puts a pointer on it. Both commits are reachable again, and nothing was lost; master stays where the reset left it."
    pins: {recover-branch: ab1afef}
    mark: {484a592: null, ab1afef: {text: recovered, tone: ok}}
```

Here is Pro Git's reflog as the command prints it:

```text
1a410ef HEAD@{0}: reset: moving to 1a410ef
ab1afef HEAD@{1}: commit: Modify repo.rb a bit
484a592 HEAD@{2}: commit: Create repo.rb
```

Each line has three fields. First the commit HEAD was on, by short ID. Then the entry's name, `HEAD@{n}`, counting moves back from now. Then what moved HEAD there: a `reset`, or a `commit` with its message. The HEAD reflog also records each switch of branch. You read it from the top until you find the line just before the mistake.

Two related helpers are worth knowing. `git reset` and `git rebase` both set `ORIG_HEAD` to where your branch was before they ran, so `git reset --hard ORIG_HEAD` right after a bad reset or rebase goes straight back. And if even the reflog is gone, `git fsck --full` lists "dangling" commits that nothing points to.

The limit is the same one Pro Git states in its undo chapter: "anything that is *committed* in Git can almost always be recovered," but "anything you lose that was never committed is likely never to be seen again." Commit early, even on a scratch branch, and the reflog has something to give back.

```quiz
question: "After a bad rebase you want your branch exactly as it was before. Which piece of information do you need, and where do you find it?"
choices:
  - text: "The commit your branch was on before the rebase; the reflog, or ORIG_HEAD, has it"
    correct: true
    why: "The rebase only moved the branch onto new copies; the old tip is still in the repository, and the reflog records where the branch was."
  - text: "The server's copy of the branch; only the remote remembers the old commits"
    why: "The old commits are still in your own repository; the server only has them if you had pushed them."
  - text: "Nothing: a rebase deletes the original commits at once"
    why: "Abandoned commits stay until the reflog expires and garbage collection runs."
```

## What goes wrong and how you'd see it

**You're on no branch.** Git warns that you are in "detached HEAD" state when you check out a tag or a commit, and `git log --oneline --decorate` no longer shows the `HEAD -> <branch>` arrow. Commits made now belong to no branch, as the first card showed. The fix is cheap if you do it before switching away: `git switch -c <name>` turns the work into a branch. If you already switched, find the commit in `git reflog` and point a branch at it.

**A commit is missing after a reset, rebase or deleted branch.** `git log` doesn't show it, but you remember making it. Look in `git reflog`, or `git reflog show <branch>` for one branch's own history, find the line just before the mistake, and run `git branch rescue <id>`. Do it soon: an unreachable entry expires after 30 days by default, and garbage collection can then remove the commit.

**A force-push erases a colleague's work.** You try to push and the server rejects it, because a colleague pushed first and your branch no longer extends the server's. The `git push` manual states the rule: a branch only accepts fast-forward updates, because "a non-fast-forward update will lose history." Forcing it with `git push --force` replaces the server's branch with yours, and your colleague's commits vanish from it. You see it later: their commits are missing from `git log origin/main`, and when they pull, Git has to merge their old commits back in.

The commits are not gone everywhere. Your colleague still has them in their clone and its reflog, and can push them again or send you their IDs. The prevention is better: fetch and merge (or rebase your unpushed commits) first, then push normally. If you really must replace a branch, `git push --force-with-lease` only overwrites it if the server's branch is still where your last fetch saw it. A forge, a server that hosts shared Git repositories, can also forbid force-pushes to `main` entirely; `gitops-primer` covers that protection.

**What the safer option is really checking.** A plain force says "make the server look like mine", whatever is there. The lease form says "make it look like mine, *if* it still looks the way I remember". If a colleague has pushed since, the memory is out of date and the push is refused.

One weakness remains. Any fetch refreshes that memory, even one that your editor runs quietly in the background, and then the check passes although you never looked at the new commits. The manual warns about this too ([git-push(1)](https://git-scm.com/docs/git-push)).

**Tags that don't match.** Two people describe "version 2.3" differently. Someone moved a published tag with `git tag -f`. Compare `git show v2.3` on both machines: if the commit IDs differ, the tag was rewritten. Make a new tag instead of moving the old one.

```quiz
question: "git push is rejected as not a fast-forward right after a colleague pushed. What should you do first?"
choices:
  - text: "Fetch and look at what they pushed, then merge or rebase your unpushed commits onto it and push again"
    correct: true
    why: "The rejection means the server has commits you don't. Bringing them in first makes your push a fast-forward, and nothing of theirs is lost."
  - text: "Push with --force, since your version is the newer one"
    why: "Force replaces the server's branch with yours and drops their commits from it; newer doesn't mean complete."
  - text: "Reset your branch to origin/main with --hard and redo your work"
    why: "That throws away your own commits for no reason; merging or rebasing keeps both sides."
```

## Summary

- Branches, tags and HEAD are pointers to commits. Most Git commands either add commits or move pointers, so you can predict what a command does by asking which pointer it moves.
- Git keeps a commit as long as a branch, a tag or HEAD can reach it. An unreachable commit stays for a while, and garbage collection removes it later.
- Use an annotated tag for a release, because it records who made it, when and why. Tags need their own push, and a published tag should never be moved.
- A stash holds unfinished changes in your clone only, and leaves out untracked files unless you ask for them.
- A merge compares both branch tips with their common ancestor. If both sides changed the same lines, Git writes both versions between markers, and you decide.
- A rebase makes new copies of commits with new IDs. Rebase only commits that nobody else relies on.
- Choose the undo by how far the change has gone: restore for files, reset for commits only you have, and revert for commits that are already shared.
- The reflog records where HEAD and each branch have been, so it can bring back almost any commit made in your clone. It can't bring back edits that were never committed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| HEAD | The pointer that says where you are, normally by naming a branch | Commits, branches and HEAD |
| Reachable | Able to be found from a branch, a tag or HEAD by following parents | Concepts for this lesson |
| Detached HEAD | The state in which HEAD points at a commit itself and not at a branch | Commits, branches and HEAD |
| Annotated tag | A tag stored as a full object with a tagger, a date and a message | Tags: names that stay put |
| Stash | A stack of unfinished changes, set aside to be applied later | The stash |
| Common ancestor | The last commit that two branches share; a three-way merge compares both tips with it | Merging, and a conflict step by step |
| Conflict | What a merge or rebase stops on when both sides changed the same lines | Merging, and a conflict step by step |
| Rebase | Replaying a branch's commits on top of another commit, as new commits | Rebase |
| Reset | Moving the tip of your branch, and in some modes the index and files too | Undo: restore, reset and revert |
| Revert | Making a new commit that reverses an earlier one | Undo: restore, reset and revert |
| Reflog | The local record of every position HEAD or a branch has had | The reflog: Git's safety net |
| Force push | Replacing the server's branch with yours, even if that drops commits | What goes wrong and how you'd see it |

## Check your understanding

1. A branch and a tag both point at a commit. What is the difference in how they behave?

   <details class="deeper"><summary>Answer</summary>

   A branch moves forward every time you commit while you are on it. A tag stays on its commit. An annotated tag also records who made it, when and why, which is why releases use them.

   </details>

2. How do you decide between `git reset` and `git revert` to undo a commit?

   <details class="deeper"><summary>Answer</summary>

   Ask whether anyone else has the commit. If it's only in your clone, reset can move the branch back. If it's pushed, revert, because it adds a commit instead of rewriting the history others already have.

   </details>

3. After a rebase, why does `git log` show different commit IDs for commits whose changes are the same?

   <details class="deeper"><summary>Answer</summary>

   A commit's ID is computed from its content, and that includes its parent. Rebasing replays each change on a new parent, so each replayed commit is a new commit with a new ID.

   </details>

4. A merge has stopped on a conflict. How would you find which files need attention, check that you removed every marker, and back out if you'd rather not finish now?

   <details class="deeper"><summary>Answer</summary>

   `git status` lists the files under "Unmerged paths". `git diff --check` reports any leftover conflict marker. `git merge --abort` tries to restore the state before the merge.

   </details>

5. Which kinds of lost work can the reflog give back, and which can't it?

   <details class="deeper"><summary>Answer</summary>

   It gives back commits, because it records every commit HEAD and each branch pointed at in your clone, until the entries expire. It can't give back edits that were never committed, such as files overwritten by `git reset --hard` or `git restore`, or anything that happened in another clone.

   </details>

## Where you'll see this

- `bash-git`: the commits, branches, fast-forward merge and push that this lesson builds on.
- `bash-primer`: how bash runs the commands and what their exit codes mean.
- `bash-troubleshooting`: tickets about the office's admin scripts, the next step after keeping them in Git.
- `gitops-primer`: why infrastructure changes go through Git, and protected branches that refuse force-pushes.
- `gitops-reading-review`: merge, squash and rebase as pull request styles, and the trap in reverting a merge.
- `gitops-repo-push`, `gitops-repo-review`: a real shared repository on a forge, with branches pushed and reviewed.
- `gitops-troubleshooting`: a push the server rejects and a change nobody reviewed, diagnosed from what Git really records.

## Reference

- [Pro Git, 1.1 About Version Control](https://git-scm.com/book/en/v2/Getting-Started-About-Version-Control): distributed systems, every clone a full copy (Introduction)
- [Pro Git, 1.2 A Short History of Git](https://git-scm.com/book/en/v2/Getting-Started-A-Short-History-of-Git): BitKeeper, 2005, the Linux kernel (Introduction)
- [Pro Git, 2.4 Undoing Things](https://git-scm.com/book/en/v2/Git-Basics-Undoing-Things): `--amend`, unstaging and discarding with `git restore`, Git 2.23.0, "dangerous command", committed work can almost always be recovered (Undo, The reflog)
- [Pro Git, 2.6 Tagging](https://git-scm.com/book/en/v2/Git-Basics-Tagging): lightweight and annotated tags, `git tag -a -m`, tagging later, pushing and deleting tags, detached HEAD on a tag (Tags, Commits branches and HEAD)
- [Pro Git, 3.1 Branches in a Nutshell](https://git-scm.com/book/en/v2/Git-Branching-Branches-in-a-Nutshell): commits and their parents, a branch as a movable pointer, HEAD (Commits branches and HEAD)
- [Pro Git, 3.2 Basic Branching and Merging](https://git-scm.com/book/en/v2/Git-Branching-Basic-Branching-and-Merging): the iss53 and hotfix story, fast-forward, three-way merge, the conflict output, markers and resolution (Merging)
- [Pro Git, 3.6 Rebasing](https://git-scm.com/book/en/v2/Git-Branching-Rebasing): the basic rebase, how it works, the golden rule, force-pushed rebases, rebase or merge (Introduction, Rebase)
- [Pro Git, 7.3 Stashing and Cleaning](https://git-scm.com/book/en/v2/Git-Tools-Stashing-and-Cleaning): what a stash saves, `stash list` output, apply, pop, drop, `--index`, `-u`, `git stash branch` (The stash)
- [Pro Git, 7.7 Reset Demystified](https://git-scm.com/book/en/v2/Git-Tools-Reset-Demystified): the three trees, reset's three steps, `--hard` destroying data, squashing, the cheat sheet (Undo)
- [Pro Git, 10.7 Maintenance and Data Recovery](https://git-scm.com/book/en/v2/Git-Internals-Maintenance-and-Data-Recovery): the hard reset and recovery example, `git reflog` output, `.git/logs/`, `git fsck --full` (The reflog)
- [git(1), Reset, restore and revert](https://git-scm.com/docs/git): what each of the three commands is about (Undo)
- [git-tag(1)](https://git-scm.com/docs/git-tag): annotated tags for release, `git describe`, On Re-tagging (Tags)
- [git-stash(1)](https://git-scm.com/docs/git-stash): untracked files and `-u`, `-a`, pop on conflict, `stash@{n}`, recovering dropped entries (The stash)
- [git-merge(1)](https://git-scm.com/docs/git-merge): `--abort` and uncommitted changes, `--ff`, `--no-ff`, `--ff-only`, pre-merge checks (Merging)
- [gitmergeconflicts(7)](https://git-scm.com/docs/gitmergeconflicts): conflict markers, diff3 style, index stages 1 to 3, `git diff --check` (Merging)
- [git-rebase(1)](https://git-scm.com/docs/git-rebase): stopping on conflicts, `--continue`, `--skip`, `--abort`, `ORIG_HEAD`, the interactive to-do list (Rebase, The reflog)
- [git-reset(1)](https://git-scm.com/docs/git-reset): `--soft`, `--mixed`, `--hard`, `ORIG_HEAD`, don't reset commits you gave to others (Undo)
- [git-restore(1)](https://git-scm.com/docs/git-restore): `--staged`, `--worktree`, `--source`, default sources (Undo)
- [git-revert(1)](https://git-scm.com/docs/git-revert): new commits that reverse old ones, clean working tree, `-m` for merges, "This reverts" (Undo)
- [git-reflog(1)](https://git-scm.com/docs/git-reflog): what reflogs record, `HEAD@{2}`, `git reflog show`, the 90-day and 30-day expiry defaults (The reflog, What goes wrong)
- [git-checkout(1), DETACHED HEAD](https://git-scm.com/docs/git-checkout): the a to f example, unreachable commits and garbage collection, keeping them with a branch (Commits branches and HEAD, What goes wrong)
- [git-push(1)](https://git-scm.com/docs/git-push): fast-forward only, NOTE ABOUT FAST-FORWARDS, `--force`, `--force-with-lease`, `--tags`, `--follow-tags` (Tags, What goes wrong)
- [Pro Git, 1.3 What is Git?](https://git-scm.com/book/en/v2/Getting-Started-What-is-Git%3F): most operations only add data (Commits branches and HEAD)
- [git-gc(1)](https://git-scm.com/docs/git-gc): unreferenced objects removed after two weeks by default (Commits branches and HEAD)
- [README of Git's first commit](https://raw.githubusercontent.com/git/git/e83c5163316f89bfbde7d9ab23ca2e25604af290/README): signing one commit's name vouches for its history (Tags)
- [Git 1.5.3 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/1.5.3.adoc): the stash command introduced (the stash, fold)
- [The Linux Kernel documentation, Rebasing and merging](https://docs.kernel.org/maintainer/rebasing-and-merging.html): retest after a rebase, published history, branches rebased by design (Rebase)
- [Git 2.23 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/2.23.0.adoc): why switch and restore were split from checkout (Undo)
- [gitfaq(7)](https://git-scm.com/docs/gitfaq): revert for a bug already in the main branch (Undo)
- [Git, "How to revert a faulty merge"](https://raw.githubusercontent.com/git/git/master/Documentation/howto/revert-a-faulty-merge.adoc): Linus Torvalds and Junio C Hamano, December 2008: a revert undoes data, not history (Undo)
- [Git 1.5.0 release notes](https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/1.5.0.adoc): the reflog's arrival in 1.4.0, on by default, HEAD's own log, protection from pruning (The reflog and its fold)
