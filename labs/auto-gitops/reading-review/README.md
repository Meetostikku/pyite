# Reading a diff, and the history each merge style leaves

## Introduction

**What this lesson is about.** `gitops-primer` told where GitOps came from: Git as the place where every change to the
infrastructure is proposed as a pull request, reviewed and recorded. This lesson looks closely at the two moments
that matter most in that flow: the reviewer reading the diff, and the forge putting the approved change into `main`.

**The problem.** A review is only as good as the reviewer's reading of the diff. And when the reviewer approves, the
forge still has to put the change into `main`, and there are several ways to do it. Each way leaves a
different shape in the history: one merge commit per pull request, one squashed commit, or every commit
copied in a straight line. The shape decides what `git log` can show you later and how you undo the
change.

**Where it came from.** From 1991 to 2002 the Linux kernel's changes were passed around as patches, which are
diffs, and as archived files. In 2002 the project moved to BitKeeper, a commercial distributed version-control system
its developers could use free of charge. In 2005 the relationship between the kernel community and BitKeeper's company
broke down, and the free license was withdrawn
([Pro Git §1.2](https://git-scm.com/book/en/v2/Getting-Started-A-Short-History-of-Git)).

On 6 April 2005 Linus Torvalds, the creator of Linux, told the kernel mailing list he had stopped using BitKeeper while he looked for a
replacement. He asked maintainers to be ready to send their work as individual patches, and wanted a much finer-grained
view of changes and easy merging ([Torvalds, 6 April 2005](https://lkml.iu.edu/hypermail/linux/kernel/0504.0/1540.html)). The
next day Torvalds made the first commit of a new tool, Git
([git.git, commit e83c516](https://github.com/git/git/commit/e83c5163316f89bfbde7d9ab23ca2e25604af290)).

**Where this lesson fits.** This is the second lesson of the GitOps module, after `gitops-primer` and before the
first lab, `gitops-repo-push`. This lesson reads one real diff line by line, then merges the same pull request in each of Gitea's
styles and compares the histories. Every output here was measured for this lesson with Git 2.47.3 on the `pyite/auto` image, on a small
example repository, the router-config repository with one file per router; the labs print their own.

## Before you start

- `gitops-primer`: pull requests, reviews and protected branches.
- `bash-git`: commits as snapshots with parents, branches as pointers, and the fast-forward merge.

The examples are router configurations. A Border Gateway Protocol (BGP) *peer*, or neighbor, is another router
that one speaks BGP with to exchange routes. An autonomous system (AS) is a set of routers under one technical
administration, and BGP names it by its AS number
([BGP-4 specification, §1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-1.1)).

## The big picture

The whole lesson in one picture: read, approve, then one of three merge styles, each leaving its own history.

```mermaid
flowchart LR
  D["read the diff<br/>(review)"] --> A{"approved"}
  A --> M["merge commit<br/>two parents"]
  A --> S["squash<br/>one new commit"]
  A --> R["rebase<br/>copies, new hashes"]
  M --> H["main's history<br/>what log shows, how to revert"]
  S --> H
  R --> H
```

```show
title: "One pull request, three histories"
text: "The same two commits merged into main in each style, as measured in this lesson's example repository."
simplifies: "Short hashes; each style was run on a fresh copy of the repository."
scene:
  type: lanes
  from: "throwaway run of the lesson's example repo, Git 2.47.3 on pyite/auto"
  lanes: [{merge: merge commit}, {squash: squash}, {rebase: rebase}]
  slots: [{main: main gets}, {hash: "Ben's hashes"}, {undo: undo with}]
simulate:
  - caption: "A merge commit adds b37a170 with two parents. A squash adds one new commit, e8ac4f4. A rebase copies both commits onto main: 5d631ae and 5e87257."
    pins: {now: main}
    mark: {merge.main: {text: "b37a170, 2 parents", tone: info}, squash.main: {text: "e8ac4f4, 1 parent", tone: info}, rebase.main: {text: "5d631ae, 5e87257", tone: info}}
  - caption: "Only the merge keeps Ben's own commits, dfc8a22 and 654d492, in main's history. Squash leaves them out; rebase makes new ones."
    pins: {now: hash}
    mark: {merge.hash: {text: kept, tone: ok}, squash.hash: {text: not in main, tone: warn}, rebase.hash: {text: new hashes, tone: warn}}
  - caption: "The shape decides the undo: revert -m 1 on the merge, revert of the one squashed commit, or a revert of each copied commit."
    pins: {now: undo}
    mark: {merge.undo: {text: "revert -m 1 b37a170", tone: ok}, squash.undo: {text: revert e8ac4f4, tone: ok}, rebase.undo: {text: revert both, tone: ok}}
```

## Concepts for this lesson

- **Parent.** The commit a commit was made on top of. Most commits have one parent; a **merge commit** has
  two, one from each side. The **first parent** is the branch you were on when you merged, usually `main`.
- **Reachable.** A commit is in a branch's history if you can get to it from the branch's tip by following
  parents. A commit nothing reaches is no longer part of any branch.
- **Hash.** A commit's name, computed from its content, its parents and its metadata. Change any of those
  and you get a different commit with a different hash.
- **Fast-forward.** Moving a branch pointer forward along existing commits, with no new commit, which works
  only when the branch's tip is an ancestor of the commit it moves to.
- **Squash.** Combining a branch's changes into one new commit with one parent.
- **Rebase.** Replaying a branch's commits, one by one, on top of another commit. Each replayed commit is a
  new commit with a new hash.
- **Linear history.** A history with no merge commits: one commit after another.

## Reading a diff

Reviewing diffs is older than Git; Git was built around it. The Linux kernel's changes were long passed around
as **patches**, which are diffs. In 2005 the project lost the tool it had moved to, and Linus Torvalds, the creator
of Linux, started Git to replace it. The Introduction tells that story, and the card below shows its steps.

**The design goals, in Pro Git's history: speed, a simple design, strong support for thousands of
parallel branches, fully distributed, and able to handle a project the size of the kernel.** A
pull request is that workflow with a web page around it: a branch, read as a diff, merged once
someone has read it. The rest of this lesson reads one.

```show
title: From emailed patches to Git, 1991–2005
text: "How the Linux kernel's changes were handled, and the day Git began (Pro Git §1.2; Torvalds, Kernel SCM saga, LKML, 6 April 2005; git.git first commit)."
simplifies: Five moments of a longer story; the dispute itself and the other tools tried in 2005 are left out. Two maintainers stand for many.
stage:
  nodes:
    m1: {at: [40, 40], kind: host, label: maintainer}
    m2: {at: [40, 220], kind: host, label: maintainer}
    linus: {at: [240, 130], kind: host, label: Linus Torvalds}
    bk: {at: [450, 40], kind: server, label: BitKeeper}
    git: {at: [450, 220], kind: server, label: Git}
  links:
    - {m1-linus: patches}
    - {m2-linus: patches}
    - linus-bk
    - linus-git
start:
  links: {linus:bk: none, linus:git: none}
tables:
  "the kernel's changes":
    columns: [when, how changes moved]
    rows: []
simulate:
  - caption: "1991–2002: changes are passed around as patches, which are diffs, and archived files (Pro Git §1.2)."
    send:
      - {from: m1, to: linus, label: patch (a diff)}
      - {from: m2, to: linus, label: patch (a diff)}
    tables: {"the kernel's changes": {set: [[1991–2002, patches and archives]]}}
  - caption: "2002: the project moves to BitKeeper, a commercial distributed system, free of charge to the kernel's developers."
    links: {linus:bk: up}
    send: [{from: linus, to: bk, label: changes}]
    ports: {bk:linus: {text: free of charge, tone: ok}}
    tables: {"the kernel's changes": {set: [["2002", BitKeeper]]}}
  - caption: "2005: the relationship breaks down and the free license is withdrawn."
    ports: {bk:linus: {text: no free license, tone: bad}}
    tables: {"the kernel's changes": {set: [[early 2005, free license withdrawn]]}}
  - caption: "6 April 2005: Torvalds stops using BitKeeper (Kernel SCM saga, LKML). He asks for individual patches, and wants finer-grained changes and easy merging."
    links: {linus:bk: down}
    send:
      - {from: m1, to: linus, label: individual patch}
      - {from: m2, to: linus, label: individual patch}
    ports: {bk:linus: {text: stopped, tone: muted}}
    tables: {"the kernel's changes": {set: [[6 April 2005, "patches again, for now"]]}}
  - caption: "7 April 2005: the first commit of Git, e83c516. Built for speed, simple design and thousands of parallel branches, it is the tool this lesson reads diffs with."
    links: {linus:git: up}
    send: [{from: linus, to: git, label: first commit}]
    ports: {git:linus: {text: e83c516, tone: ok}}
    tables: {"the kernel's changes": {set: [[7 April 2005, first commit of Git]]}}
```

A diff is what a reviewer actually reads, so read it the way Git writes it. Here is pull request #1 from
`gitops-primer`, as `git diff main...add-r3-peer -- routers/r1.conf` prints it (the pull request's other
file, a new `routers/r2.conf`, follows in the full diff):

```text
diff --git a/routers/r1.conf b/routers/r1.conf
index 97d7eb4..184d82a 100644
--- a/routers/r1.conf
+++ b/routers/r1.conf
@@ -4,6 +4,8 @@ router bgp 65001
  bgp router-id 10.255.0.1
  neighbor 10.0.1.1 remote-as 65002
  neighbor 10.0.1.1 description r2
+ neighbor 10.0.2.1 remote-as 65003
+ neighbor 10.0.2.1 description r3
  !
  address-family ipv4 unicast
   network 10.255.0.1/32
```

The command first. `git diff A...B`, with three dots, shows what `B` changed since it split off from `A`, at the
commit where the two last met (the **merge base**):
Git's documentation says it "is equivalent to `git diff $(git merge-base A B) B`". That is the
pull request's own change, and it is what a forge shows. Two dots, `git diff main add-r3-peer`, compare the
two tips instead, so anything merged into `main` since the branch was made shows up too, backwards.

Line by line:

| Line | What it says |
|---|---|
| `diff --git a/… b/…` | one file's diff begins; `a/` is the old version, `b/` the new |
| `index 97d7eb4..184d82a 100644` | the old and new file contents' object names (blobs), and the file's mode, unchanged |
| `--- a/…`, `+++ b/…` | which lines below come from the old file (`-`) and which from the new (`+`) |
| `@@ -4,6 +4,8 @@` | a **hunk**: in the old file, 6 lines from line 4; in the new file, 8 lines from line 4 |
| `router bgp 65001` after `@@` | a hint of where you are: by default Git shows the nearest earlier line that starts with a letter |
| a line starting with a space | context, unchanged; Git shows 3 lines either side by default |
| `+ neighbor 10.0.2.1 …` | a line added |
| a line starting with `-` | a line removed (a changed line shows as one removed and one added) |

Six old lines became eight: two added, nothing removed. That count is a first check for the reviewer. A
diff that says it adds a peer but also removes a line deserves a question.

**What a reviewer asks of a configuration diff.** The diff shows the lines; the reviewer asks what they
do. Does the change do what the description says, and nothing else? Are the values right against the
source they came from (here, r3's AS number and the link's addresses)? Which routers and peers does it
touch, and in what order will it be applied? How would it be undone? A comment on a specific line, rather
than on the whole pull request, keeps the discussion next to the code it is about.

```show
title: "Reading pull request #1's diff, line by line"
text: "Step through the diff as a reviewer reads it: where, how much, then what."
simplifies: "The diff of routers/r1.conf only, split over the steps; the full diff then adds a second file, routers/r2.conf."
scene: {type: terminal, host: "ana@laptop: router-config", prompt: "$", from: "throwaway run of the lesson's example repo, Git 2.47.3 on pyite/auto"}
simulate:
  - caption: "diff --git and the ---/+++ lines: one file, routers/r1.conf, old version a/ and new version b/. The index line names the two file contents; the mode 100644 is unchanged."
    run:
      cmd: git diff main...add-r3-peer -- routers/r1.conf
      out: |
        diff --git a/routers/r1.conf b/routers/r1.conf
        index 97d7eb4..184d82a 100644
        --- a/routers/r1.conf
        +++ b/routers/r1.conf
      hl: {"--- a/routers/r1.conf": info, "+++ b/routers/r1.conf": info}
  - caption: "The hunk header: six lines from line 4 of the old file become eight from line 4 of the new, inside the router bgp block."
    run: {cmd: "", out: "@@ -4,6 +4,8 @@ router bgp 65001", hl: {"-4,6 +4,8": warn, "router bgp 65001": info}}
  - caption: "Lines that start with a space are context, unchanged: the existing peer 10.0.1.1 (r2) stays as it was."
    run:
      cmd: ""
      out: |2
          bgp router-id 10.255.0.1
          neighbor 10.0.1.1 remote-as 65002
          neighbor 10.0.1.1 description r2
      hl: {"neighbor 10.0.1.1 description r2": muted}
  - caption: "Two + lines and no - lines: a new peer 10.0.2.1, remote-as 65003, described as r3."
    run:
      cmd: ""
      out: |
        + neighbor 10.0.2.1 remote-as 65003
        + neighbor 10.0.2.1 description r3
      hl: {"+ neighbor 10.0.2.1 remote-as 65003": ok, "+ neighbor 10.0.2.1 description r3": ok}
  - caption: "Three more context lines close the hunk. Now the questions the diff can't answer: is 65003 r3's AS, is 10.0.2.1 r3's end of the link, and how is it undone?"
    run:
      cmd: ""
      out: |2
          !
          address-family ipv4 unicast
           network 10.255.0.1/32
  - caption: "The whole pull request in one line per file: r1.conf gains the two peer lines, and a second commit adds routers/r2.conf. Ana reads that one too before she approves."
    run:
      cmd: git diff --stat main...add-r3-peer
      out: |2
         routers/r1.conf | 2 ++
         routers/r2.conf | 2 ++
         2 files changed, 4 insertions(+)
      hl: {"routers/r2.conf": warn}
```

```quiz
question: "A pull request's branch was made a week ago, and main has had five merges since. Which diff shows only what the pull request changes?"
choices:
  - text: "git diff main...branch, with three dots, which starts from the commit where the branch split off"
    correct: true
    why: "Three dots compare the merge base with the branch, so main's later changes don't appear."
  - text: "git diff main branch, comparing the two tips"
    why: "That includes main's five merges as if the branch removed them, which buries the real change."
  - text: "git log main..branch"
    why: "That lists the branch's commits, not the lines they change."
```

<details class="deeper"><summary>Going deeper: one change, more than one correct diff</summary>

A diff is not a recording of what the author typed. Git stores each commit as a snapshot of the files,
as `bash-git` showed. When you ask for a diff, Git compares two snapshots and works out a list of
removed and added lines that turns the old file into the new one. Often more than one list does the job.

Picture a new block added between two blocks that both end with the same ` !` line. Git can show the
added lines as starting just after the first ` !`, or just before it, with the ` !` moved. Both are
correct. Applied to the old file, both give exactly the new file. They only look different to a person.

So Git has more than one way to choose. Its documentation lists four algorithms for
`--diff-algorithm`:

| Algorithm | What git-diff's documentation says |
|---|---|
| `myers` | "The basic greedy diff algorithm. Currently, this is the default." |
| `minimal` | "Spend extra time to make sure the smallest possible diff is produced." |
| `patience` | Use the "patience diff" algorithm |
| `histogram` | "extends the patience algorithm to 'support low-occurrence common elements'" |

The `minimal` line tells you something about the default: the default is fast, and it is not always the
smallest diff. When a diff seems to rewrite a block that the description says nothing about, ask Git to
draw it another way before you judge the change. `git diff --histogram main...add-r3-peer` uses the
`histogram` algorithm for one command. `--histogram` and `--patience` are short forms of
`--diff-algorithm=histogram` and `--diff-algorithm=patience`, and the `diff.algorithm` setting changes
the default for every diff. The change itself is the same. Only the way it is drawn changes.

These algorithms have a history of their own. The first diff came out of Bell Laboratories. J. W. Hunt
(Stanford University) and M. D. McIlroy (Bell Laboratories) described it in Computing Science Technical
Report #41, dated July 1976. Its abstract states the goal every later algorithm shares: report the
differences "expressed as a minimal list of line changes to bring either file into agreement with the
other". To do that, diff solves "the longest common subsequence problem" to find the lines that don't
change, the longest run of lines both files share in the same order
([Hunt and McIlroy, 1976](https://mcilroy.cs.dartmouth.edu/diff.pdf)).

Git's default, named myers in its manual, is "the basic greedy diff algorithm"
([git-diff](https://git-scm.com/docs/git-diff)). It carries the name of Eugene W. Myers, whose paper "An O(ND) Difference
Algorithm and Its Variations" appeared in Algorithmica in 1986 ([Myers, 1986](https://doi.org/10.1007/BF01840446)).

Patience diff starts differently. Bram Cohen, writing about its advantages in 2010, described one of its
steps in a line: "Find all lines which occur exactly once on both sides, then do longest common subsequence
on those lines, matching them up." His example is a file where a function is deleted at the end and a new one added at the
start, and where a plain longest-common-subsequence diff matches one function's curly brackets with
another's and draws a confusing result ([Cohen, 2010](https://bramcohen.livejournal.com/73318.html)).

A router file has repeated lines of the same kind, such as the separators that hold only an
exclamation mark, and those can never be the unique lines patience diff anchors on. So when a diff of a
configuration looks strange, asking for the patience or histogram drawing is a cheap second opinion.

Three more options help a reviewer read a configuration diff. Each one changes what you see, not what
gets merged.

- **Whitespace.** `-b` (`--ignore-space-change`) "ignores whitespace at line end, and considers all
  other sequences of one or more whitespace characters to be equivalent." `-w`
  (`--ignore-all-space`) goes further and ignores whitespace "even if one line has whitespace where the
  other line has none."
  These help when someone re-indented a file and changed one value in the middle.
  But whitespace is still a change Git will commit, and some files care about it. In YAML (YAML Ain't Markup Language), indentation
  is structure, and `py-reading-data-formats` showed that a tab in the indentation stops the file from
  loading. Use `-w` to find the real change, then read the diff without it before you approve.
- **Words, not lines.** Git compares whole lines, so changing `remote-as 65002` to `remote-as 65003`
  shows a whole line removed and a whole line added. `--word-diff` marks only the words that changed
  inside the line. "By default, words are delimited by whitespace", so here it would point at the
  number alone.
- **Moved lines.** `--color-moved` colors moved lines differently from lines that are really new or
  really gone. In a file a device reads from top to bottom, moving a line can change what it does, so
  a move still needs reading. The color tells you that the line's text did not change, only its place.

Renames are a guess too. Git doesn't record that a file was renamed. It sees a file removed and a file
added, and `-M` decides whether the pair is a rename by how much of the file stayed the same: "The
default similarity index is 50%." If someone renames `routers/r2.conf` and changes a few lines, the
diff shows a rename with the edits. If they change most of it, the diff shows one file deleted and a new
one added. That is the same change, drawn differently again.

</details>

## The same pull request, merged each way

Gitea offers these merge styles, named in its source and in `app.ini`'s `DEFAULT_MERGE_STYLE` (whose
default is `merge`):

| Gitea style | What it does | Git's equivalent |
|---|---|---|
| `merge` | creates a merge commit | `git merge --no-ff` |
| `rebase` | rebases the branch, then fast-forwards | `git rebase`, then `git merge --ff-only` |
| `rebase-merge` | rebases, then creates a merge commit | `git rebase`, then `git merge --no-ff` |
| `squash` | squashes the commits into one, then commits it | `git merge --squash`, then `git commit` |
| `fast-forward-only` | fast-forwards if possible, otherwise fails | `git merge --ff-only` |

The example: pull request #1 has two commits on `add-r3-peer`, `dfc8a22` "Peer r1 with r3 over
10.0.2.0/31" and `654d492` "Add r2 hostname". Meanwhile `main` moved on: `1ab8633` "Set the r1 login
banner". So the two lines of history have split:

```text
* 654d492 Add r2 hostname
* dfc8a22 Peer r1 with r3 over 10.0.2.0/31
| * 1ab8633 Set the r1 login banner
|/
* b9f50c6 Add r1 BGP configuration
```

<details class="deeper"><summary>Going deeper: the merge base, and why a merge reads only three snapshots</summary>

Every style in the table starts from the same question: where did the two lines of history last meet?
That commit is the **merge base**. Here it is `b9f50c6`, the commit both `1ab8633` and `dfc8a22` were
made on top of. `git merge-base main add-r3-peer` prints it.

A merge that isn't a fast-forward is a **three-way merge**. Git takes three snapshots: the merge base,
your side (`main`, called *ours*) and the other side (the branch, called *theirs*).

It works out what
each side changed since the base. If only one side changed a part of a file, Git takes that side's
version. If neither changed it, it stays as it was. If both sides changed the same lines in different
ways, Git can't choose, and that is a conflict (later in this lesson). In the example, the banner commit
and Ben's peer lines changed different parts of the files, so Git combined them without asking.

Git's default way of doing this is called `ort`. Git's documentation says it "is the default merge
strategy when pulling or merging one branch", and that it "can only resolve two heads using a 3-way
merge algorithm." History can be tangled enough that two branches have more than one best common
ancestor. Then `ort` "creates a merged tree of the common ancestors and uses that as the reference tree
for the 3-way merge."

One sentence in the same documentation explains a lot of this lesson: "only the heads and the merge
base are considered when performing a merge, not the individual commits." Three things follow from it.

1. **The three-dot diff is half a merge.** `git diff main...add-r3-peer` is the diff from the merge base
   to *theirs*. That is exactly the part of the merge the pull request brings in. So a forge shows it as
   "the change".
2. **The number of commits doesn't matter to the result.** Ben could have made one commit or ten. The
   merge only sees where his branch ends. That is why a squash, a rebase and a merge commit all end with
   the same files in this example. Only the history around those files differs.
3. **A revert changes the base, not the past.** After a merge, the next merge base for Ben's branch is
   at or past his merged commits. A revert adds a new commit on top and leaves those commits as
   ancestors. So a second merge doesn't see them as new. That is the trap in *Undoing a merged pull
   request* below.

</details>

### A merge commit

`git merge --no-ff` makes a commit whose parents are both tips: in Git's words, branches "must be tied
together by a merge commit that has both of them as its parents".

```text
*   b37a170 Merge pull request #1: Peer r1 with r3
|\
| * 654d492 Add r2 hostname
| * dfc8a22 Peer r1 with r3 over 10.0.2.0/31
* | 1ab8633 Set the r1 login banner
|/
* b9f50c6 Add r1 BGP configuration
```

Both of Ben's commits keep their hashes; they are now reachable from `main` through the merge's second
parent. `git log --first-parent` follows only first parents, so it prints `b37a170`, `1ab8633`, `b9f50c6`:
one line per pull request, with the detail one step away. To undo the whole pull request, revert the one
merge commit against its first parent: `git revert -m 1 b37a170`.

```show
title: "Merge commit: two parents, nothing rewritten"
text: "Step through git merge --no-ff of add-r3-peer into main."
simplifies: "Short hashes and shortened messages; the files each commit changes are left out."
scene:
  type: tree
  layout: graph
  rows: [main, add-r3-peer]
  pins: {main: info, add-r3-peer: ok}
  from: "throwaway run of the lesson's example repo, Git 2.47.3 on pyite/auto"
  nodes:
    - {id: b9f50c6, row: main, label: r1 BGP configuration}
    - {id: 1ab8633, row: main, parents: [b9f50c6], label: r1 login banner}
    - {id: dfc8a22, row: add-r3-peer, parents: [b9f50c6], label: Peer r1 with r3}
    - {id: 654d492, row: add-r3-peer, parents: [dfc8a22], label: Add r2 hostname}
    - {id: b37a170, row: main, parents: [1ab8633, 654d492], label: "Merge #1", hidden: true}
start: {pins: {main: 1ab8633, add-r3-peer: 654d492}}
simulate:
  - caption: "Before: main is at 1ab8633, the branch at 654d492. Both grew from b9f50c6, so the history has split."
    mark: {b9f50c6: {text: merge base, tone: info}}
  - caption: "git merge --no-ff makes b37a170 with two parents: 1ab8633 first (main) and 654d492 second (the branch). main moves to it."
    add: [b37a170]
    pins: {main: b37a170}
    mark: {b9f50c6: null, b37a170: {text: 2 parents, tone: ok}}
  - caption: "Ben's two commits keep their hashes. They are part of main now, reached through the merge's second parent."
    mark: {dfc8a22: {text: same hash, tone: ok}, 654d492: {text: same hash, tone: ok}}
  - caption: "git log --first-parent main prints b37a170, 1ab8633, b9f50c6: one line per merged pull request. git revert -m 1 b37a170 would undo the whole pull request in one commit."
    mark: {dfc8a22: null, 654d492: null, b37a170: {text: first parent, tone: info}, 1ab8633: {text: first parent, tone: info}, b9f50c6: {text: first parent, tone: info}}
```

### A squash

`git merge --squash` builds the combined change "as if a real merge happened (except for the merge
information)", and doesn't commit; the commit you make next has one parent.

```text
* e8ac4f4 Peer r1 with r3 (#1)
* 1ab8633 Set the r1 login banner
* b9f50c6 Add r1 BGP configuration
```

`main` is linear: one commit per pull request, whose diff is the whole pull request. Ben's two commits
are not in `main` at all. They still exist on his branch, and on the forge's pull request page, until the
branch is deleted.

Because no merge was recorded, Git doesn't know the branch was merged:
`git branch --merged` lists only branches "whose tips are reachable", and `add-r3-peer`'s tip isn't, so
it isn't listed. Teams that squash usually delete the branch once it is merged, so it isn't merged twice by mistake. To undo, revert the one squashed commit: `git revert e8ac4f4`.

```show
title: "Squash: one new commit, one parent"
text: "Step through a squash merge of the same pull request."
simplifies: "Short hashes and shortened messages; the squash commit's message is the one the merger writes."
scene:
  type: tree
  layout: graph
  rows: [main, add-r3-peer]
  pins: {main: info, add-r3-peer: ok}
  from: "throwaway run of the lesson's example repo, Git 2.47.3 on pyite/auto"
  nodes:
    - {id: b9f50c6, row: main, label: r1 BGP configuration}
    - {id: 1ab8633, row: main, parents: [b9f50c6], label: r1 login banner}
    - {id: e8ac4f4, row: main, parents: [1ab8633], label: "Peer r1 with r3 (#1)", hidden: true}
    - {id: dfc8a22, row: add-r3-peer, parents: [b9f50c6], label: Peer r1 with r3}
    - {id: 654d492, row: add-r3-peer, parents: [dfc8a22], label: Add r2 hostname}
start: {pins: {main: 1ab8633, add-r3-peer: 654d492}}
simulate:
  - caption: "git merge --squash add-r3-peer puts both commits' changes in the index and stops: \"Squash commit -- not updating HEAD\". No commit, no merge recorded."
    mark: {dfc8a22: {text: staged (in the index), tone: info}, 654d492: {text: staged (in the index), tone: info}}
  - caption: "git commit makes e8ac4f4 on top of 1ab8633, with one parent. Its diff is the whole pull request. main moves to it."
    add: [e8ac4f4]
    pins: {main: e8ac4f4}
    mark: {dfc8a22: null, 654d492: null, e8ac4f4: {text: 1 parent, tone: ok}}
  - caption: "Ben's commits are not reachable from main. git branch --merged main lists only main itself, because add-r3-peer's tip isn't in main's history."
    mark: {654d492: {text: "not merged (--merged)", tone: warn}}
  - caption: "Linear history, one commit per pull request. Undo with git revert e8ac4f4. Once the branch is deleted, its own commits are gone from the record."
    pins: {add-r3-peer: null}
    mark: {654d492: {text: no branch, tone: muted}, dfc8a22: {text: no branch, tone: muted}}
```

### A rebase

Rebasing replays each commit "on top of" the new base. Pro Git: the result is new commits, "similar but
different" from the originals. Then `main` fast-forwards to the last one:

```text
* 5e87257 Add r2 hostname
* 5d631ae Peer r1 with r3 over 10.0.2.0/31
* 1ab8633 Set the r1 login banner
* b9f50c6 Add r1 BGP configuration
```

Linear again, and every commit of the pull request is kept, but with new hashes: `dfc8a22` became
`5d631ae` and `654d492` became `5e87257`, because their parents changed.

Nothing in the history says these
two commits were one pull request; the forge's page and the commit messages are the only link. To undo,
revert both commits (`git revert` takes several commits, or a range). The final snapshot is identical to
the merge commit's: Pro Git says "there is no difference in the end product of the integration, but
rebasing makes for a cleaner history."

`rebase-merge` combines the two: it rebases, then adds a merge
commit anyway, so the history has the pull request's bracket and no crossing lines.

Pro Git's rule for rebasing applies to the forge as well: "Do not rebase commits that exist outside your
repository and that people may have based work on." A forge rebasing a pull request's commits as it
merges them is fine; rebasing `main` itself never is, which is what *Disable force push* on `main` protects.

<details class="deeper"><summary>Going deeper: what a commit's hash covers, and why a rebase can't keep it</summary>

A commit's hash is not a number someone picked. It is computed from the commit's own text, so to see
why a rebase changes it, look at what that text holds. Pro Git lists it: a commit "specifies the
top-level tree for the snapshot of the project at that point; the parent commits if any; the
author/committer information ... and a timestamp; a blank line, and then the commit message."

Each part is itself named by a hash:

- A **blob** holds one file's content and nothing else, not even its name. The `index 97d7eb4..184d82a`
  line of the diff above names two blobs: the old and the new content of `routers/r1.conf`.
- A **tree** holds a folder: for each entry a mode, a name and the hash of a blob or of another tree.
  Names live here, which is how one blob can appear under two names.
- A **commit** names one tree (the whole snapshot), its parents, the author, the committer and the
  message.

Git's documentation says how a name is made: the hash "of the concatenation of its type, length, a nul
byte, and the object's ... content." Change one byte anywhere and the hash changes. A changed file gives
a new blob, so a new tree, so a new commit. A changed parent is a changed line in the commit's text, so
it gives a new commit too, even when every file is the same.

That is the whole reason a rebase gives new hashes. Replaying `dfc8a22` on top of `1ab8633` writes a
commit whose `parent` line says `1ab8633` instead of `b9f50c6`. Its tree also differs, because the
banner change is now in the snapshot. So it can only be a new commit, `5d631ae`.

The two names in a commit help here. Pro Git: "The author is the person who originally wrote the work,
whereas the committer is the person who last applied the work." A rebase keeps the author, and the
original author date too: git-rebase needs a separate option to use the current time "instead of using
the author date of the original commit".

The committer is whoever replayed it, stamped at the time of
the replay: another option uses the author's date "instead of using the current time as the committer
date", which tells you the current time is the default. `git log --format='%an %cn'` prints the
author's name and the committer's name side by side: `%an` is the "author name" and `%cn` the
"committer name".

The hash function has a history of its own. Git names everything with the Secure Hash Algorithm 1
(SHA-1). On 23 February 2017 the SHAttered attack showed a practical SHA-1
collision: two different inputs with the same hash. Git 2.13.0 and later use "a hardened SHA-1
implementation by default, which isn't vulnerable to the SHAttered attack", and "in late 2018 the
project picked SHA-256 as its successor hash." Git's transition plan explains why this matters so much:
Git "is a content addressable filesystem", where the name of a thing is its content's hash.

For a reviewer, this is what makes an approval mean something. When you approve a pull request at
`654d492`, that name stands for one exact snapshot with one exact history. Nobody can change a line
under it and keep the name. That is why Gitea marks earlier reviews stale when new commits arrive, as
`gitops-repo-review` shows: the name you approved is no longer the name being merged.

</details>

```show
title: "Rebase: the same changes, new commits"
text: "Step through Gitea's rebase style: replay, then fast-forward."
simplifies: "The old commits are drawn where they were; Git keeps them only while something (a branch, a reflog) still points at them."
scene:
  type: tree
  layout: graph
  rows: [main, add-r3-peer]
  pins: {main: info, add-r3-peer: ok}
  from: "throwaway run of the lesson's example repo, Git 2.47.3 on pyite/auto"
  nodes:
    - {id: b9f50c6, row: main, label: r1 BGP configuration}
    - {id: 1ab8633, row: main, parents: [b9f50c6], label: r1 login banner}
    - {id: 5d631ae, row: main, parents: [1ab8633], label: Peer r1 with r3, hidden: true}
    - {id: 5e87257, row: main, parents: [5d631ae], label: Add r2 hostname, hidden: true}
    - {id: dfc8a22, row: add-r3-peer, parents: [b9f50c6], label: Peer r1 with r3}
    - {id: 654d492, row: add-r3-peer, parents: [dfc8a22], label: Add r2 hostname}
start: {pins: {main: 1ab8633, add-r3-peer: 654d492}}
simulate:
  - caption: "git rebase main, on the branch: Git finds where it split off (b9f50c6) and saves each of its commits' changes."
    mark: {b9f50c6: {text: split off here, tone: info}}
  - caption: "It applies the first change on top of 1ab8633. Same change, new parent, so a new commit: 5d631ae."
    add: [5d631ae]
    mark: {b9f50c6: null, 5d631ae: {text: was dfc8a22, tone: warn}}
  - caption: "Then the second change on top of that: 5e87257. The branch now points at the copy."
    add: [5e87257]
    pins: {add-r3-peer: 5e87257}
    mark: {5e87257: {text: was 654d492, tone: warn}}
  - caption: "main is an ancestor of 5e87257 now, so git merge --ff-only moves it there: \"Updating 1ab8633..5e87257, Fast-forward\". No merge commit; one straight line."
    pins: {main: 5e87257}
  - caption: "The old commits are reachable from nothing in main. Anyone who built on dfc8a22 has a commit main no longer contains; that is why shared branches are never rebased."
    mark: {dfc8a22: {text: unreachable, tone: muted}, 654d492: {text: unreachable, tone: muted}}
```

<details class="deeper"><summary>Going deeper: where rebased-away commits go, and what a later rebase drops</summary>

"Unreachable" doesn't mean "deleted", at least not straight away. In your own clone, Git keeps a
**reflog** for each branch and for `HEAD`: a local diary of every commit the pointer has stood on. Run
`git reflog` after a rebase and the old tip is still listed. Each entry has a name like `HEAD@{2}`,
which means, in the documentation's words, "where HEAD used to be two moves ago". You can switch to it
or put a branch on it. That is how you get back a commit you rebased away by mistake.

The diary is not kept forever. `git gc` is Git's housekeeping command. You rarely run it yourself:
when everyday commands create objects, they check "whether the repository has grown substantially
since the last maintenance, and if so run `git gc` automatically." Its documentation says it "tries very hard not to delete objects that
are referenced anywhere in your repository": branches, tags, the index, remote-tracking branches,
"reflogs (which may reference commits in branches that were later amended or rewound)", and anything
else under `refs/`. But reflog entries expire:

| Setting | Default | What it covers |
|---|---|---|
| `gc.reflogExpire` | 90 days | reflog entries in general |
| `gc.reflogExpireUnreachable` | 30 days | entries "not reachable from the current tip", typically the commits before an amend or a rebase |
| `gc.pruneExpire` | 2 weeks ago | how old an unreachable object must be before it is deleted |

The second line is the one that matters after a rebase. Git's documentation says these entries are
"generally created as a result of using `git commit --amend` or `git rebase`", and since they "are not
part of the current project most users will want to expire them sooner". So the reflog is a safety
net for weeks, not a place to keep work.

A reflog is also local: git-reflog's documentation says it
records when references "were updated in the local repository". Your reflog knows what your clone
did. It knows nothing about Ben's clone, or about what the forge did on its side.

Now Ben's situation from the quiz below: his old branch still has `dfc8a22` and `654d492`, and `main`
has the copies `5d631ae` and `5e87257`. If he runs `git rebase main` on that branch, he might expect
his two old commits to be replayed a second time. They usually aren't. Git's rebase documentation says
that commits which are "clean cherry-picks" (commits whose changes match a commit already upstream) of a commit already upstream "are detected and dropped as a
preliminary step".

Git compares the changes themselves, not the hashes, so it can tell the copies apart
from new work. It only works when the changes are "literally the same before and after the rebase". In
this example they are, because the forge's rebase replayed them without conflicts. So only Ben's new
commit is replayed.

If someone had edited one of the copies while resolving a conflict, Git would not
recognize it, and Ben would have to sort the duplicates out himself.

The same page opens its section on this problem with the plain rule: rebasing a branch "that others
have based work on is a bad idea: anyone downstream of it is forced to manually fix their history."

</details>

### Fast-forward only

`fast-forward-only` merges only when `main` hasn't moved since the branch split off. Here it had, so
`git merge --ff-only add-r3-peer` refuses: "Not possible to fast-forward, aborting.", exit status 128. The
author first brings the branch up to date (Gitea can update a pull request's branch by rebasing it, its
`rebase-update-only` action), and then the fast-forward works. Nothing is made at merge time: `main` ends
up at exactly the commit the branch had, the one the checks ran on.

```show
title: "Fast-forward only: refused, updated, accepted"
text: "main moved after the branch was made. Step through the refusal and the fix."
simplifies: "Git's hint lines before the fatal line, git switch and rebase's progress lines are left out."
scene:
  - {type: terminal, host: "ana@laptop: router-config", prompt: "$", from: "throwaway run of the lesson's example repo, Git 2.47.3 on pyite/auto"}
  - type: tree
    layout: graph
    rows: [main, add-r3-peer]
    pins: {main: info, add-r3-peer: ok}
    from: "throwaway run of the lesson's example repo, Git 2.47.3 on pyite/auto"
    nodes:
      - {id: b9f50c6, row: main, label: r1 BGP configuration}
      - {id: 1ab8633, row: main, parents: [b9f50c6], label: r1 login banner}
      - {id: 5d631ae, row: main, parents: [1ab8633], label: Peer r1 with r3, hidden: true}
      - {id: 5e87257, row: main, parents: [5d631ae], label: Add r2 hostname, hidden: true}
      - {id: dfc8a22, row: add-r3-peer, parents: [b9f50c6], label: Peer r1 with r3}
      - {id: 654d492, row: add-r3-peer, parents: [dfc8a22], label: Add r2 hostname}
start: {pins: {main: 1ab8633, add-r3-peer: 654d492}}
simulate:
  - caption: "main's tip, 1ab8633, is not an ancestor of the branch's tip, 654d492. A fast-forward would lose the banner commit, so Git refuses, with exit status 128."
    run: {cmd: git merge --ff-only add-r3-peer, out: "fatal: Not possible to fast-forward, aborting.", hl: {"Not possible to fast-forward": bad}}
    mark: {1ab8633: {text: not an ancestor, tone: bad}}
  - caption: "The branch is updated by rebase: its two changes are replayed on top of 1ab8633 as new commits."
    run: {cmd: git rebase main, out: "Successfully rebased and updated refs/heads/add-r3-peer.", hl: {"Successfully rebased": ok}}
    add: [5d631ae, 5e87257]
    pins: {add-r3-peer: 5e87257}
    mark: {1ab8633: null, dfc8a22: {text: old, tone: muted}, 654d492: {text: old, tone: muted}}
  - caption: "Back on main, the same command works: main is an ancestor of the branch's tip, so it simply moves to 5e87257. No new commit is made at merge time."
    run:
      cmd: git merge --ff-only add-r3-peer
      out: |
        Updating 1ab8633..5e87257
        Fast-forward
         routers/r1.conf | 2 ++
         routers/r2.conf | 2 ++
         2 files changed, 4 insertions(+)
      hl: {"Fast-forward": ok, "1ab8633..5e87257": info}
    pins: {main: 5e87257}
```

<details class="deeper"><summary>Going deeper: the branch rules that sit next to the merge styles</summary>

The merge style decides the shape of the history. Gitea's protected-branch rules decide which merges
are allowed at all. Several of them only make sense once you know the shapes above. Each rule below is
quoted from Gitea's protected-branches page.

- **Disable force push**: "Block history rewrites". A force push is how someone would rebase `main`
  itself and push the result. This rule refuses it, so the commits other people built on stay in
  `main`'s history.
- **Block merge if the pull request is outdated**: "Require the latest changes from the base branch".
  The pull request's branch must already contain `main`'s tip.
  Think about the three-way merge again.
  If `main`'s tip is an ancestor of the branch, the merge base *is* `main`'s tip, so only the branch's
  side has any changes. Whatever the style, the snapshot that lands on `main` is then the snapshot the
  branch already had, the one its checks ran on. `fast-forward-only` gets the same guarantee in a
  stricter way: it refuses to make any new commit at all.
- **Dismiss stale approvals**: "Remove approvals when new commits change the pull request content".
  This is the hash idea from the rebase section, applied to people. An approval was for one exact set of
  commits. New commits are a different set, so the approval stops counting. `gitops-repo-push` turns
  this on for `main`, and `gitops-repo-review` shows a review marked stale.
- **Block merge on rejected reviews**: "Block merges while an official reviewer requests changes".
- **Protected file patterns**: "block direct pushes that change matching files". The documentation's
  own examples are `.drone.yml` and `docs/**.txt`. The same kind of pattern could cover the files that
  decide what a pipeline runs, such as `.gitea/workflows/` in `cicd-pipe`, so that they change only
  through a reviewed pull request.

The first two rules work together. If outdated pull requests are blocked, the author has to update the
branch whenever `main` moves. If that update is a rebase, the branch gets new commits with new hashes,
and the reviewer should read it again. The next fold shows how to see exactly what the update changed.

</details>

```quiz
question: "Six months later you want git log on main to show one line per pull request, with the individual commits still in the history. Which style gives that?"
choices:
  - text: "Merge commits: git log --first-parent shows one line per pull request, and the commits stay reachable through each merge's second parent"
    correct: true
    why: "Only a merge commit keeps both the bracket around the pull request and the commits inside it."
  - text: "Squash, because each pull request is one commit"
    why: "One line per pull request, yes, but the individual commits are not in main's history at all."
  - text: "Rebase, because the history is linear"
    why: "Every commit is kept, but nothing marks where one pull request ends and the next begins."
```

```quiz
question: "Pull request #1 was rebased and merged. Ben still has his old branch with dfc8a22 and adds a commit on top. What has he got?"
choices:
  - text: "A branch based on commits that aren't in main, whose changes are in main under other hashes"
    correct: true
    why: "Rebasing made 5d631ae and 5e87257; his branch still holds the originals, so he should start again from main."
  - text: "A branch that is now part of main, since its commits were merged"
    why: "The merged commits are copies with new hashes; his originals are not reachable from main."
  - text: "Nothing: Git deleted the old commits when the rebase finished"
    why: "Git keeps commits while anything points at them; his branch still does."
```

<details class="deeper"><summary>Going deeper: re-reviewing a branch that was rebased, with git range-diff</summary>

Ben's branch was out of date, so he rebased it on `main` and pushed. You had already read his two
commits. What changed? A plain diff can't tell you easily. `git diff main...add-r3-peer` shows the
whole pull request again, and you would have to read every line a second time. A diff between his old
tip and his new tip is worse: it also shows everything `main` gained in between, as if Ben had written
it.

The question is really "how does the new version of his commits differ from the old version?" That is
a diff of diffs, and Git has a command for it. git-range-diff's documentation: it shows "the
differences between two versions of a patch series, or more generally, two commit ranges."

It works in
two steps. First it pairs each old commit with the new commit that corresponds to it. "Two commits are
said to correspond when the diff between their patches (i.e. the author information, the commit message
and the commit diff) is reasonably small compared to the patches' size." Then it lists the pairs,
showing for each one whether its patch changed, and how.

In practice there are two ways to name the ranges:

| Form | Means |
|---|---|
| `git range-diff <base> <old-tip> <new-tip>` | compare `<base>..<old-tip>` with `<base>..<new-tip>` |
| `git range-diff <old-tip>...<new-tip>` | compare the commits on each side since the two tips last met |

`<base>` doesn't have to be exactly where each version split off. The documentation's own example is
the case of a rebase: after rebasing a branch `my-topic`, `git range-diff my-topic@{u} my-topic@{1}
my-topic` "would show the differences introduced by the rebase". `@{u}` is the branch's upstream, and
`@{1}` is where the branch stood before its last move, read from the reflog.

For Ben's branch, a clean rebase gives the dull answer you hope for: two pairs, both patches the same.
`dfc8a22` and `5d631ae` match, and so do `654d492` and `5e87257`. If he had to resolve a conflict
during the rebase, or slipped in a small edit, the matching pair shows that edit and nothing else. That
is the line to read before you approve again. The documentation suggests running it straight after a
rebase that needed conflicts resolved, to "compare the changes introduced by the rebase".

</details>

```quiz
question: "You approved Ben's two commits. He rebased the branch on main to bring it up to date and pushed. What shows you whether he changed anything in his own commits?"
choices:
  - text: "git range-diff with the old and new tips, which pairs each old commit with its new copy and shows only where their patches differ"
    correct: true
    why: "git-range-diff compares two versions of a patch series; a clean rebase shows both pairs as the same, and any edit shows up in its pair."
  - text: "git diff between his old tip and his new tip"
    why: "That also shows everything main gained in between, as if Ben had written it."
  - text: "Comparing the hashes: if they changed, he changed something"
    why: "A rebase always gives new hashes, because the parents change. The hashes can't tell a clean rebase from an edited one."
```

## Undoing a merged pull request, and why a revert can bite later

| Style | main holds | Undo the pull request with |
|---|---|---|
| merge | one merge commit, the branch's commits behind it | `git revert -m 1 <merge>` |
| squash | one commit | `git revert <commit>` |
| rebase | each commit, new hashes | `git revert` of each, newest first, or a range |

A revert is a new commit and rewrites nothing, so it is safe on a protected `main`. It is reviewed and
merged like any change.

One trap comes with reverting a merge. Git's documentation: "Reverting a merge commit declares that you
will never want the tree changes brought in by the merge. As a result, later merges will only bring in
tree changes introduced by commits that are not ancestors of the previously reverted merge."

So if Ben
fixes his branch and merges it again, Git sees his first two commits as already merged and brings in only
the new fix. The peer lines don't come back. Git's how-to on reverting a faulty merge gives the way out:
"first revert the previous revert", then merge the fix.

```show
title: "Why the peer lines don't come back"
text: "Pull request #1 was merged as b37a170, then reverted with git revert -m 1. Ben fixes his branch and merges it again."
simplifies: "The commits from this lesson's merge example; the revert, the fix and the second merge follow Git's documentation, not a run."
scene: {type: table, from: "throwaway run of the lesson's example repo (Git 2.47.3); later steps from Git's docs"}
tables:
  "Ben's branch":
    columns: [commit, "already in main's history?", second merge brings]
    rows:
      - [dfc8a22 Peer r1 with r3, "yes, through b37a170", "?"]
      - [654d492 Add r2 hostname, "yes, through b37a170", "?"]
      - [the new fix, "no", "?"]
simulate:
  - caption: "The revert undid the changes but rewrote nothing: dfc8a22 and 654d492 are still ancestors of main, through the merge b37a170."
    mark: {"Ben's branch": {dfc8a22 Peer r1 with r3: info, 654d492 Add r2 hostname: info}}
  - caption: "The second merge brings in only commits that main doesn't already have: the new fix."
    tables: {"Ben's branch": {set: [[the new fix, "no", its change]]}}
    mark: {"Ben's branch": {the new fix: ok}}
  - caption: "The first two commits count as merged, so their peer lines stay reverted. Nothing warns you."
    tables: {"Ben's branch": {set: [[dfc8a22 Peer r1 with r3, "yes, through b37a170", nothing], [654d492 Add r2 hostname, "yes, through b37a170", nothing]]}}
    mark: {"Ben's branch": {dfc8a22 Peer r1 with r3: bad, 654d492 Add r2 hostname: bad}}
  - caption: "Git's how-to: revert the revert first, which brings the original lines back, then merge the fix."
    mark: {"Ben's branch": {dfc8a22 Peer r1 with r3: ok, 654d492 Add r2 hostname: ok}}
```

```quiz
question: "Pull request #1 was merged with a merge commit, then undone with git revert -m 1. Ben fixes his branch and merges it again. What reaches main?"
choices:
  - text: "Only the new fix; his first two commits count as already merged, so their peer lines stay reverted"
    correct: true
    why: "Git's documentation: later merges bring in only commits that are not ancestors of the reverted merge. Revert the revert first, then merge the fix."
  - text: "All three commits again, because the revert removed the first two"
    why: "A revert is a new commit and rewrites nothing. The first two commits are still in main's history, so Git treats them as merged."
  - text: "A merge conflict on every line the revert touched"
    why: "Git finds nothing to merge from the first two commits, so there is nothing to conflict. That is why nothing warns you."
```

<details class="deeper"><summary>Going deeper: finding the change that broke it, in each history shape</summary>

Undoing a change assumes you know which change to undo. Often you don't. A router lost a peer some time
in the last month, and `main` has had forty merges since. This is where the shape of the history pays
off, or costs you.

**Searching for a line.** If you know what the broken line looks like, ask Git which commits touched
it. Pro Git calls `-S` Git's "pickaxe" option: it "takes a string and shows only those commits that
changed the number of occurrences of that string." So `git log -S "neighbor 10.0.2.1" --oneline`
lists the commits that added or removed that peer, newest first.

In each part of the command, `-S`
gives the text to look for, the quotes keep the space in it, and `--oneline` prints one short line per
commit.

In a squashed history the answer is the pull request's one commit. In a merge-commit or
rebased history it is the author's own commit, inside the pull request. A clean pickaxe hit is the
fastest answer there is.

**Searching by testing.** If all you have is "it worked then, it's broken now", use `git bisect`. Its
documentation: it "uses a binary search algorithm to find which commit in your project's history
introduced a bug." You mark one commit good and one bad. Git checks out a commit halfway between, you
test it, and each answer halves what is left. Forty candidate commits need about six tests, because 2
to the 6th power is 64.

You don't even have to do the testing by hand. `git bisect run <command>` runs a command at each step
and reads its exit code. The command "should exit with code 0 if the current source code is good/old,
and exit with a code between 1 and 127 (inclusive), except 125, if the current source code is
bad/new." Code 125 means "this commit cannot be tested, skip it".

The router repository already has
a command of that kind. In `gitops-repo-hooks`, `tools/render.py --check` "exits 1 and names the stale
files" when a rendered file doesn't match its data. So `git bisect run python3 tools/render.py --check`
would find the first commit where the data and the files fell out of step, with no person in the loop.

**How the shape changes the search.**

- With **squash**, every commit on `main` is a whole pull request that passed review. Bisect lands on a
  pull request, which is usually what you want to revert.
- With **rebase**, every commit of every pull request is on `main`, including the halfway ones. Some of
  them may never have worked on their own: a first commit that adds a peer, and a second that fixes its
  address. Bisect can land on that halfway commit and blame it.
- With **merge commits**, both options are open. `git bisect start --first-parent` makes bisect
  "follow only the first parent commit upon seeing a merge commit." The merge is then identified as the
  change that brought the bug, and its ancestors on the branch are ignored. The documentation says this
  "is particularly useful in avoiding false positives when a merged branch contained broken or
  non-buildable commits, but the merge itself was OK." Once you know the merge, you can bisect inside
  that one pull request if you want the exact commit.

So the choice of merge style is partly a choice about how you will hunt for mistakes later. A team
that squashes gives up the detail inside each pull request and gets a history where every point was
reviewed. A team that keeps merge commits keeps both views, at the cost of a history that is harder to
read without `--first-parent`.

</details>

```quiz
question: "main uses merge commits. A bug arrived with one of the last twenty merges, and some merged branches contain commits that never passed the render check on their own. Which bisect start avoids blaming those?"
choices:
  - text: "git bisect start --first-parent, so bisect tests only main's own line of merges and names the merge that brought the bug"
    correct: true
    why: "git-bisect's documentation: --first-parent follows only the first parent at a merge, and is useful when a merged branch contained broken commits but the merge itself was OK."
  - text: "A plain git bisect start, because bisect skips commits that fail the test"
    why: "Bisect skips only commits the test marks with exit code 125. A broken halfway commit that exits 1 counts as bad and can be blamed."
  - text: "git log -S, because it tests each commit"
    why: "The pickaxe searches for a string in the changes; it runs no test at all."
```

## Merge conflicts: when Git can't decide

When both sides changed the same lines, Git can't know which is right. In this example Ana and Ben each
changed r1's interface description:

```text
interface eth1
 ip address 10.0.1.0/31
<<<<<<< HEAD
 description r2 via cable C14
=======
 description to-r2 (10G)
>>>>>>> ben
!
```

Between `<<<<<<<` and `=======` is the version on the branch you are on (`HEAD`); between `=======` and
`>>>>>>>` the version being merged in. Git leaves the markers in the file and makes no commit until
someone edits the file into its right form, `git add`s it and commits; `git merge --abort` gives up and
puts everything back.

The right form may be either line, or a third line that keeps both facts. Git
decides by lines of text, not by what a router will do with them, so a person must choose, and the
resolution is part of what a reviewer should read.

```show
title: "Two edits to one line: a conflict"
text: "Ana and Ben both change r1's eth1 description, then the branches meet."
simplifies: "One file and one conflicting line; the index's three stages (base, ours, theirs) are left out, and the hand edit is one step."
scene:
  - {type: terminal, host: "ana@laptop: r1-config", prompt: "$", from: "throwaway run (two branches, one line), Git 2.47.3 on pyite/auto"}
  - type: tree
    layout: graph
    rows: [main, ben]
    pins: {main: info, ben: ok}
    from: "throwaway run (two branches, one line), Git 2.47.3 on pyite/auto"
    nodes:
      - {id: 4e0c3ba, row: main, label: Add r1 eth1}
      - {id: d468f7b, row: main, parents: [4e0c3ba], label: "eth1: which cable"}
      - {id: 062e24b, row: ben, parents: [4e0c3ba], label: "eth1: the speed"}
      - {id: a8d4c59, row: main, parents: [d468f7b, 062e24b], label: "Merge branch 'ben'", hidden: true}
start: {pins: {main: d468f7b, ben: 062e24b}}
simulate:
  - caption: "Ana, on main, wrote which cable it is; Ben, on his branch, wrote the speed. Both changed line 3 of r1.conf, the eth1 description."
    mark: {d468f7b: {text: line 3, tone: warn}, 062e24b: {text: line 3, tone: warn}}
  - caption: "git merge ben: both sides changed the same line since the base, so Git can't pick. It stops without a commit."
    run:
      cmd: git merge ben
      out: |
        Auto-merging r1.conf
        CONFLICT (content): Merge conflict in r1.conf
        Automatic merge failed; fix conflicts and then commit the result.
      hl: {"CONFLICT (content)": bad}
  - caption: "The file holds both versions between markers: HEAD's (Ana's, on main) above =======, ben's below."
    run:
      cmd: cat r1.conf
      out: |
        interface eth1
         ip address 10.0.1.0/31
        <<<<<<< HEAD
         description r2 via cable C14
        =======
         description to-r2 (10G)
        >>>>>>> ben
        !
      hl: {"<<<<<<< HEAD": warn, "=======": warn, ">>>>>>> ben": warn}
  - caption: "A person writes the line that is right, here one with both facts, and removes the markers."
    run:
      cmd: cat r1.conf
      out: |
        interface eth1
         ip address 10.0.1.0/31
         description r2 via cable C14 (10G)
        !
      hl: {"description r2 via cable C14 (10G)": ok}
  - caption: "git add and git commit finish the merge: a8d4c59 has two parents. That resolution is part of the change to review."
    run: {cmd: git add r1.conf && git commit --no-edit, out: "[main a8d4c59] Merge branch 'ben'", hl: {a8d4c59: ok}}
    add: [a8d4c59]
    pins: {main: a8d4c59}
    mark: {d468f7b: null, 062e24b: null, a8d4c59: {text: resolved, tone: ok}}
```

<details class="deeper"><summary>Going deeper: seeing the base in a conflict (diff3 and zdiff3)</summary>

The default conflict shows two versions: yours and theirs. But a three-way merge had three, and the
missing one is often the one you need. Was the line `description r2` before both edits? Did one side
only add `(10G)` to the old text, while the other replaced it? The two-version view can't say. You
have to go and look at the base commit yourself.

Git can write the base into the file too. The setting is `merge.conflictStyle`. git-merge's
documentation describes the choices:

| Style | What the conflict shows |
|---|---|
| `merge` (the default) | `<<<<<<<`, one side's changes, `=======`, the other side's, `>>>>>>>` |
| `diff3` | the same, plus a marker line of seven vertical bars and "the original text before the `=======` marker" |
| `zdiff3` | like `diff3`, but "removes matching lines on the two sides from the conflict region when those matching lines appear near either the beginning or end of a conflict region" |

`git config --global merge.conflictStyle zdiff3` turns it on for every repository you use.
`git config` changes a setting. `--global` writes it to your own `~/.gitconfig` "rather than the
repository `.git/config`", so it applies everywhere you work. `merge.conflictStyle` is the setting's
name and `zdiff3` its value.

In Ana and Ben's case
the conflict would then show three pieces between the markers: Ana's line, the eth1 description as it
was in the base commit `4e0c3ba`, and Ben's line. With the base in view, you can tell what each person
meant to change, and a resolution that keeps both facts is easier to write.

Why isn't it the default? The documentation gives the trade-off: the default style "tends to produce
smaller conflict regions than diff3, both because of the exclusion of the original text, and because
when a subset of lines match on the two sides, they are just pulled out of the conflict region."
`zdiff3` is the middle way: the base is shown, and lines both sides agree on are still trimmed off the
edges.

Two habits help a reviewer with a merge that had conflicts.

First, read what the person did at the conflict, not only the branch. By default `git show` prints a merge commit as a "dense combined" diff,
which leaves out "uninteresting hunks whose contents in the parents have only two variants and the
merge result picks one of them without modification." What stays is mostly where the result matches
neither parent, which is where someone wrote something new.

`git show --remerge-diff a8d4c59` goes
one step further. Git redoes the merge in a temporary tree, "potentially containing files with
conflict markers", and shows the diff from that to the real merge commit. In other words, it shows the
conflict as Git left it and exactly what the person changed to resolve it.

Second, the resolution is new content
that neither author wrote as it now stands, so it deserves the same questions as any other line: is
the value right, and does the router read it the way the person meant?

</details>

```quiz
question: "A merge reports CONFLICT in r1.conf. A colleague deletes the markers and Ben's line, keeps Ana's, and commits. What does Git check?"
choices:
  - text: "Nothing about meaning: once the markers are gone and the file is added, Git accepts the commit, so a lost line is only caught by a reviewer or a test"
    correct: true
    why: "Git merges and resolves by lines of text; whether the result is the right configuration is a person's or a check's job."
  - text: "Git refuses the commit, because one side's change was dropped"
    why: "Git doesn't track which side's lines survive; any content the person adds is the resolution."
  - text: "Git keeps Ben's line in a hidden file and re-applies it at the next merge"
    why: "Nothing is kept: the commit holds exactly what was resolved."
```

## Summary

- A diff is a list of hunks. The line that starts each hunk gives the start and the length in the old and the new file, so it tells you by how many lines the file grows or shrinks.
- The three-dot diff compares a branch with the commit where it split off from main, which is the pull request's own change. The two-dot diff compares the two tips, so it also shows whatever main gained meanwhile.
- A merge commit keeps the author's commits and their hashes, and following first parents still shows one line per pull request.
- A squash leaves one new commit per pull request on main. A rebase leaves a copy of every commit, with new hashes because the parents changed.
- A fast-forward-only merge makes nothing new. It refuses if main has moved since the branch split off.
- The style decides the undo: a merge commit is reverted against its first parent, a squash as one commit, and a rebase commit by commit.
- After a merge has been reverted, merging the branch again brings in only the new commits. Revert the revert first, then merge the fix.
- Git reports a conflict when both sides changed the same lines. It decides by lines of text, not by what a router will do with them, so a person must choose, and the choice deserves a review.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hunk | one block of a diff: a range of lines in the old file and the matching range in the new one | Reading a diff |
| Context line | an unchanged line shown around a change, 3 on either side by default | Reading a diff |
| Parent | the commit a commit was made on top of; a merge commit has two | Concepts for this lesson |
| First parent | the branch you were on when you merged, usually main | Concepts for this lesson |
| Merge base | the commit where two lines of history last met | Reading a diff |
| Reachable | in a branch's history: you can get to the commit from the tip by following parents | Concepts for this lesson |
| Hash | a commit's name, computed from its content, its parents and its metadata | Concepts for this lesson |
| Fast-forward | moving a branch pointer forward along existing commits, with no new commit | Concepts for this lesson |
| Squash | combining a branch's changes into one new commit with one parent | Concepts for this lesson |
| Rebase | replaying a branch's commits, one by one, on top of another commit | Concepts for this lesson |
| Linear history | a history with no merge commits: one commit after another | Concepts for this lesson |
| Conflict markers | the lines Git writes into a file around the two versions it could not choose between | Merge conflicts: when Git can't decide |

## Check your understanding

1. In `@@ -12,7 +12,6 @@`, how many lines did the change remove, at the least?

   <details class="deeper"><summary>Answer</summary>

   At least one: seven old lines became six. The hunk could also replace lines, shown as a `-` and a `+`
   each, but overall one more line was removed than added.

   </details>

2. After a squash merge, why does `git branch --merged` not list the pull request's branch?

   <details class="deeper"><summary>Answer</summary>

   A squash makes a new commit with one parent and records no merge, so the branch's own tip is not
   reachable from `main`, which is what `--merged` checks.

   </details>

3. Why does a rebased pull request's commit have a different hash from the one the author pushed?

   <details class="deeper"><summary>Answer</summary>

   A commit's hash covers its parent too. The rebase replays the change on a different parent, so the
   result is a new commit, with the same change and a new name.

   </details>

4. A merged pull request was reverted with `git revert -m 1`. The author fixes the branch and merges it
   again. What goes wrong, and how is it avoided?

   <details class="deeper"><summary>Answer</summary>

   Git treats the branch's earlier commits as already merged, so only the new fix comes in and the
   original change stays undone. Revert the revert first, then merge the fix.

   </details>

## Where you'll see this

- `gitops-repo-review`: review a pull request on the lab's Gitea, comment on a line, request a change,
  merge it, and compare the history a squash and a merge commit leave.
- `gitops-repo-push`: the protected `main` and the merge styles its repository allows.
- `gitops-repo-secrets`: rewriting history on purpose, and why everyone re-clones afterwards.
- `gitops-troubleshooting`: a ticket where a change went missing after a merge.
- `bash-git`: commits, parents, branches and the fast-forward this lesson builds on.

## Reference

- Scott Chacon and Ben Straub, [Pro Git, §1.2 A Short History of Git](https://git-scm.com/book/en/v2/Getting-Started-A-Short-History-of-Git): patches and archived files 1991–2002, BitKeeper from 2002, the free-of-charge status revoked in 2005, the goals of speed, simple design, thousands of parallel branches, fully distributed, large projects (reading a diff, Introduction).
- Linus Torvalds, ["Kernel SCM saga.."](https://lkml.iu.edu/hypermail/linux/kernel/0504.0/1540.html), Linux kernel mailing list, 6 April 2005: he has stopped using BitKeeper while evaluating alternatives; maintainers to send individual patches; a finer-grained view of changes and easy merging (Introduction).
- [git.git, commit e83c516](https://github.com/git/git/commit/e83c5163316f89bfbde7d9ab23ca2e25604af290), Linus Torvalds, 7 April 2005: "Initial revision of git", the first commit (Introduction).
- [RFC 4271: A Border Gateway Protocol 4 (BGP-4)](https://www.rfc-editor.org/rfc/rfc4271.html#section-1.1), §1.1: what an autonomous system is, and BGP peers (Before you start).
- [git-diff](https://git-scm.com/docs/git-diff): the `diff --git` header, the `index` line with blob names and mode, 3 lines of context by default (`-U`), `git diff A...B` "is equivalent to `git diff $(git merge-base A B) B`" (reading a diff); `--diff-algorithm` with `myers` ("Currently, this is the default"), `minimal`, `patience` and `histogram`; `-b`, `-w`, `--word-diff`, `--color-moved`; `-M` and "The default similarity index is 50%" (one change, more than one correct diff).
- J. W. Hunt and M. D. McIlroy, ["An Algorithm for Differential File Comparison"](https://mcilroy.cs.dartmouth.edu/diff.pdf), Bell Laboratories Computing Science Technical Report #41, July 1976 (scanned copy on McIlroy's Dartmouth page): the authors' affiliations, diff's "minimal list of line changes", the longest common subsequence problem (one change, more than one correct diff).
- [git-diff](https://git-scm.com/docs/git-diff) (diff-algorithm option): myers, "the basic greedy diff algorithm", is the current default (one change, more than one correct diff).
- E. W. Myers, ["An O(ND) Difference Algorithm and Its Variations"](https://doi.org/10.1007/BF01840446), Algorithmica 1(1-4), 1986, pp. 251-266 (title, journal and year per Crossref; one change, more than one correct diff).
- Bram Cohen, ["Patience Diff Advantages"](https://bramcohen.livejournal.com/73318.html), his blog, 30 March 2010: the unique-lines step, the example of a function deleted at the end and another added at the start (one change, more than one correct diff).
- [GNU Diffutils manual: Detailed Description of Unified Format](https://www.gnu.org/software/diffutils/manual/html_node/Detailed-Unified.html): the `---`/`+++` header, hunk ranges written as start,count, and the space, `+` and `-` line prefixes (reading a diff).
- [gitattributes: Defining a custom hunk-header](https://git-scm.com/docs/gitattributes): by default the text after `@@` is "a line that begins with an alphabet, an underscore or a dollar sign" (reading a diff).
- [Gitea source, models/repo/git.go](https://github.com/go-gitea/gitea/blob/main/models/repo/git.go): the merge styles `merge`, `rebase`, `rebase-merge`, `squash`, `fast-forward-only`, `manually-merged`, and `rebase-update-only` for updating a pull request's branch by rebase (merge styles).
- [Gitea documentation: Configuration Cheat Sheet](https://docs.gitea.com/administration/config-cheat-sheet): `[repository.pull-request]` `DEFAULT_MERGE_STYLE`, default `merge` (merge styles).
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): Disable force push, Block merge if the pull request is outdated (merge styles); "Block history rewrites", "Require the latest changes from the base branch", "Remove approvals when new commits change the pull request content", "Block merges while an official reviewer requests changes", protected file patterns with the examples `.drone.yml` and `docs/**.txt` (the branch rules).
- [git-merge](https://git-scm.com/docs/git-merge): `--ff`, `--no-ff`, `--ff-only` ("refuse to merge and exit with a non-zero status"), `--squash` ("as if a real merge happened (except for the merge information)"), merge commits with both branches as parents, conflict markers, `git merge --abort` (merge styles, conflicts); `ort` as "the default merge strategy when pulling or merging one branch", the 3-way merge and the merged tree of several common ancestors, "only the heads and the merge base are considered" (the merge base); `merge.conflictStyle` `merge`, `diff3` and `zdiff3`, and why the default gives smaller conflict regions (seeing the base in a conflict).
- [Pro Git, §3.6 Rebasing](https://git-scm.com/book/en/v2/Git-Branching-Rebasing): replaying commits, "similar but different" new commits, the same end snapshot as a merge, "Do not rebase commits that exist outside your repository and that people may have based work on", history as a record against history as a story (rebase).
- [git-branch](https://git-scm.com/docs/git-branch): `--merged` lists branches "whose tips are reachable" (squash).
- [git-log](https://git-scm.com/docs/git-log): `--first-parent`, `--graph`, `--oneline` (what each style shows).
- [git-revert](https://git-scm.com/docs/git-revert): reverting several commits, `-m parent-number`, and "Reverting a merge commit declares that you will never want the tree changes brought in by the merge" (undoing).
- [Git how-to: revert a faulty merge](https://github.com/git/git/blob/master/Documentation/howto/revert-a-faulty-merge.adoc): re-merging after a revert means "you would want to first revert the previous revert" (undoing).
- [git-merge-base](https://git-scm.com/docs/git-merge-base): finds "the best common ancestor(s) between two commits to use in a three-way merge" (the merge base).
- [Pro Git, §10.2 Git Objects](https://git-scm.com/book/en/v2/Git-Internals-Git-Objects): blobs hold content without the file name, trees hold names, a commit holds the tree, the parents, author and committer with timestamps, and the message (what a hash covers).
- [Pro Git, §2.3 Viewing the Commit History](https://git-scm.com/book/en/v2/Git-Basics-Viewing-the-Commit-History): "The author is the person who originally wrote the work, whereas the committer is the person who last applied the work"; `git log -S`, the "pickaxe" (what a hash covers; finding the change).
- [Git documentation: hash function transition](https://git-scm.com/docs/hash-function-transition): a "content addressable filesystem"; an object's name is the hash of its type, length, a nul byte and its content; SHAttered, 23 February 2017; a hardened SHA-1 by default from Git 2.13.0; SHA-256 picked in late 2018 (what a hash covers).
- [git-rebase](https://git-scm.com/docs/git-rebase): `--reset-author-date` and `--committer-date-is-author-date` (the author date is kept, the committer date is the current time); clean cherry-picks "detected and dropped as a preliminary step"; patch IDs "literally the same"; rebasing a branch others built on "is a bad idea" (what a hash covers; where rebased-away commits go).
- [pretty-formats](https://git-scm.com/docs/pretty-formats): `%an` "author name", `%cn` "committer name" (what a hash covers).
- [git-reflog](https://git-scm.com/docs/git-reflog): reflogs record updates "in the local repository"; `HEAD@{2}` (where rebased-away commits go).
- [git-gc](https://git-scm.com/docs/git-gc): automatic `git gc`; objects kept while referenced, reflogs included; `gc.reflogExpire` 90 days, `gc.reflogExpireUnreachable` 30 days, `gc.pruneExpire` 2 weeks (where rebased-away commits go).
- [git-range-diff](https://git-scm.com/docs/git-range-diff): comparing "two versions of a patch series"; how commits are paired; the `<base> <rev1> <rev2>` and `<rev1>...<rev2>` forms; the after-rebase example with `@{u}` and `@{1}` (re-reviewing a rebased branch).
- [git-bisect](https://git-scm.com/docs/git-bisect): the binary search, `git bisect run` exit codes 0, 1–127 except 125, and 125 to skip; `--first-parent` "particularly useful in avoiding false positives when a merged branch contained broken or non-buildable commits" (finding the change).
- [git-show](https://git-scm.com/docs/git-show): merge commits shown as `dense-combined` by default, omitting "uninteresting hunks"; `--remerge-diff` (seeing the base in a conflict).
- [git-config](https://git-scm.com/docs/git-config): `--global` writes to `~/.gitconfig` "rather than the repository `.git/config`" (seeing the base in a conflict).
- Every `git log --graph`, `git diff`, conflict and `--ff-only` output in this lesson was measured with Git 2.47.3 (the `pyite/auto` image) on a small example repository made for it.
