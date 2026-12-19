# Reading a diff, and the history each merge style leaves

## Before you start

- `gitops-primer`: pull requests, reviews and protected branches.
- `bash-git`: commits as snapshots with parents, branches as pointers, and the fast-forward merge.

## The big picture

A review is only as good as the reviewer's reading of the diff. And when the reviewer approves, the
forge still has to put the change into `main`, and there are several ways to do it. Each way leaves a
different shape in the history: one merge commit per pull request, one squashed commit, or every commit
copied in a straight line. The shape decides what `git log` can show you later and how you undo the
change.

This lesson reads one real diff line by line, then merges the same pull request three ways and compares
the histories. Every output here was measured for this lesson with Git 2.50.1 on a small example
repository, the router-config repository with one file per router; the labs print their own.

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

A diff is what a reviewer actually reads, so read it the way Git writes it. Here is pull request #1 from
`gitops-primer`, as `git diff main...add-r3-peer` prints it:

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

The command first. `git diff A...B`, with three dots, shows what `B` changed since it split off from `A`:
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
simplifies: "One file and one hunk; a diff of several files repeats the same parts for each file."
stage:
  nodes:
    old: {at: [60, 60], icon: "📄", label: "a/routers/r1.conf"}
    new: {at: [60, 240], icon: "📄", label: "b/routers/r1.conf"}
    rev: {at: [420, 150], icon: "👤", label: Ana (reviewer)}
  links: [old-rev, new-rev]
tables:
  "what Ana knows":
    columns: [read, tells her]
    rows: []
simulate:
  - caption: "diff --git and the ---/+++ lines: one file, routers/r1.conf, old version a/ and new version b/. No rename, no mode change."
    send: [{from: old, to: rev, label: "--- a/", color: "#c2255c"}, {from: new, to: rev, label: "+++ b/", color: "#2b8a3e", at: 0.3}]
    tables: {"what Ana knows": {set: [[file, "only r1.conf changes"]]}}
  - caption: "@@ -4,6 +4,8 @@ router bgp 65001: six lines from line 4 become eight, inside the router bgp block."
    tables: {"what Ana knows": {set: [[size, "6 lines become 8"], [where, "router bgp 65001"]]}}
  - caption: "The context lines, starting with a space, are unchanged: the existing peer 10.0.1.1 (r2) stays as it was."
    send: [{from: old, to: rev, label: "context: r2 peer", color: "#1c7ed6"}]
    tables: {"what Ana knows": {set: [[context, "r2's peer untouched"]]}}
  - caption: "Two + lines and no - lines: a new peer 10.0.2.1, remote-as 65003, described as r3."
    send: [{from: new, to: rev, label: "+2 lines", color: "#2b8a3e"}]
    tables: {"what Ana knows": {set: [[change, "add peer 10.0.2.1 AS 65003"]]}}
  - caption: "Now the questions the diff can't answer itself: is 65003 r3's AS, is 10.0.2.1 r3's end of the link, and how is it undone? She checks, then approves or comments on the line."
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

## Three ways to merge the same pull request

Gitea offers these merge styles, named in its source and in `app.ini`'s `DEFAULT_MERGE_STYLE` (whose
default is `merge`):

| Gitea style | What it does | Git's equivalent |
|---|---|---|
| `merge` | creates a merge commit | `git merge --no-ff` |
| `rebase` | rebases the branch, then fast-forwards | `git rebase`, then `git merge --ff-only` |
| `rebase-merge` | rebases, then creates a merge commit | `git rebase`, then `git merge --no-ff` |
| `squash` | squashes the commits into one, then commits it | `git merge --squash`, then `git commit` |
| `fast-forward-only` | fast-forwards if possible, otherwise fails | `git merge --ff-only` |

The example: pull request #1 has two commits on `add-r3-peer`, `4380aa6` "Peer r1 with r3 over
10.0.2.0/31" and `35ae519` "Add r2 hostname". Meanwhile `main` moved on: `48ac363` "Set the r1 login
banner". So the two lines of history have split:

```text
* 35ae519 Add r2 hostname
* 4380aa6 Peer r1 with r3 over 10.0.2.0/31
| * 48ac363 Set the r1 login banner
|/
* c6f51a9 Add r1 BGP configuration
```

### A merge commit

`git merge --no-ff` makes a commit whose parents are both tips: in Git's words, branches "must be tied
together by a merge commit that has both of them as its parents".

```text
*   5b5e83e Merge pull request #1: Peer r1 with r3
|\
| * 35ae519 Add r2 hostname
| * 4380aa6 Peer r1 with r3 over 10.0.2.0/31
* | 48ac363 Set the r1 login banner
|/
* c6f51a9 Add r1 BGP configuration
```

Both of Ben's commits keep their hashes; they are now reachable from `main` through the merge's second
parent. `git log --first-parent` follows only first parents, so it prints `5b5e83e`, `48ac363`, `c6f51a9`:
one line per pull request, with the detail one step away. To undo the whole pull request, revert the one
merge commit against its first parent: `git revert -m 1 5b5e83e`.

```show
title: "Merge commit: two parents, nothing rewritten"
text: "Step through git merge --no-ff of add-r3-peer into main."
simplifies: "Commits are drawn as tiles with their short hashes; each line joins a commit to its parent. Chips name the branch pointing at a commit."
stage:
  nodes:
    c6: {at: [40, 140], icon: "📸", label: "c6f51a9"}
    b48: {at: [300, 40], icon: "📸", label: "48ac363 banner"}
    p43: {at: [300, 240], icon: "📸", label: "4380aa6 r3 peer"}
    p35: {at: [560, 240], icon: "📸", label: "35ae519 r2 hostname"}
    m5b: {at: [820, 140], icon: "🔀", label: "5b5e83e merge"}
  links: [c6-b48, c6-p43, p43-p35, b48-m5b, p35-m5b]
start:
  ports: {b48:m5b: {text: main, tone: ok}, p35:m5b: {text: add-r3-peer, tone: info}}
  links: {b48:m5b: blocked, p35:m5b: blocked}
tables:
  "main's history":
    columns: [order, commit]
    rows:
      - ["1", c6f51a9]
      - ["2", 48ac363]
simulate:
  - caption: "Before: main is at 48ac363, the branch at 35ae519. The merge commit doesn't exist yet (its lines are drawn blocked)."
  - caption: "git merge --no-ff makes 5b5e83e with two parents: 48ac363 first (main) and 35ae519 second (the branch). main moves to it."
    send: [{from: b48, to: m5b, label: "parent 1", color: "#2b8a3e"}, {from: p35, to: m5b, label: "parent 2", color: "#1c7ed6"}]
    links: {b48:m5b: up, p35:m5b: up}
    ports: {b48:m5b: null, m5b:b48: {text: main, tone: ok}}
    tables: {"main's history": {set: [["3", "5b5e83e (merge #1)"]]}}
  - caption: "Ben's two commits keep their hashes. They are part of main now, reached through the merge's second parent."
    ports: {p43:c6: {text: same hash, tone: ok}, p35:p43: {text: same hash, tone: ok}}
  - caption: "git log --first-parent walks c6f51a9, 48ac363, 5b5e83e: one line per merged pull request. git revert -m 1 5b5e83e would undo the whole pull request in one commit."
```

### A squash

`git merge --squash` builds the combined change "as if a real merge happened (except for the merge
information)", and doesn't commit; the commit you make next has one parent.

```text
* a19f8ef Peer r1 with r3 (#1)
* 48ac363 Set the r1 login banner
* c6f51a9 Add r1 BGP configuration
```

`main` is linear: one commit per pull request, whose diff is the whole pull request. Ben's two commits
are not in `main` at all. They still exist on his branch, and on the forge's pull request page, until the
branch is deleted. Because no merge was recorded, Git doesn't know the branch was merged:
`git branch --merged` lists only branches "whose tips are reachable", and `add-r3-peer`'s tip isn't, so
it isn't listed. Teams that squash usually delete the branch once it is merged, so it isn't merged twice by mistake. To undo, revert the one squashed commit: `git revert a19f8ef`.

```show
title: "Squash: one new commit, one parent"
text: "Step through a squash merge of the same pull request."
simplifies: "The same commits as the card above; the squash commit's message is the one the merger writes."
stage:
  nodes:
    c6: {at: [40, 140], icon: "📸", label: "c6f51a9"}
    b48: {at: [300, 40], icon: "📸", label: "48ac363 banner"}
    sq: {at: [560, 40], icon: "📦", label: "a19f8ef squash of #1"}
    p43: {at: [300, 240], icon: "📸", label: "4380aa6 r3 peer"}
    p35: {at: [560, 240], icon: "📸", label: "35ae519 r2 hostname"}
  links: [c6-b48, b48-sq, c6-p43, p43-p35]
start:
  ports: {b48:sq: {text: main, tone: ok}, p35:p43: {text: add-r3-peer, tone: info}}
  links: {b48:sq: blocked}
tables:
  "main's history":
    columns: [order, commit, parents]
    rows:
      - ["1", c6f51a9, "0"]
      - ["2", 48ac363, "1"]
simulate:
  - caption: "git merge --squash add-r3-peer puts both commits' changes in the index and stops. No commit, no merge recorded."
    send: [{from: p35, to: p43, label: "changes of both", color: "#1c7ed6"}]
  - caption: "git commit makes a19f8ef on top of 48ac363 with one parent. Its diff is the whole pull request. main moves to it."
    send: [{from: b48, to: sq, label: "one parent", color: "#2b8a3e"}]
    links: {b48:sq: up}
    ports: {b48:sq: null, sq:b48: {text: main, tone: ok}}
    tables: {"main's history": {set: [["3", a19f8ef, "1"]]}}
  - caption: "Ben's commits are not reachable from main. git branch --merged doesn't list add-r3-peer, because its tip isn't in main's history."
    ports: {p35:p43: {text: "not --merged", tone: warn}}
  - caption: "Linear history, one commit per pull request. Undo with git revert a19f8ef; the branch's own commits are gone from main's record once the branch is deleted."
```

### A rebase

Rebasing replays each commit "on top of" the new base. Pro Git: the result is new commits, "similar but
different" from the originals. Then `main` fast-forwards to the last one:

```text
* 1b0e910 Add r2 hostname
* 7241b34 Peer r1 with r3 over 10.0.2.0/31
* 48ac363 Set the r1 login banner
* c6f51a9 Add r1 BGP configuration
```

Linear again, and every commit of the pull request is kept, but with new hashes: `4380aa6` became
`7241b34` and `35ae519` became `1b0e910`, because their parents changed. Nothing in the history says these
two commits were one pull request; the forge's page and the commit messages are the only link. To undo,
revert both commits (`git revert` takes several commits, or a range). The final snapshot is identical to
the merge commit's: Pro Git says "there is no difference in the end product of the integration, but
rebasing makes for a cleaner history." `rebase-merge` combines the two: it rebases, then adds a merge
commit anyway, so the history has the pull request's bracket and no crossing lines.

Pro Git's rule for rebasing applies to the forge as well: "Do not rebase commits that exist outside your
repository and that people may have based work on." A forge rebasing a pull request's commits as it
merges them is fine; rebasing `main` itself never is, which is what *Disable force push* on `main` protects.

```show
title: "Rebase: the same changes, new commits"
text: "Step through Gitea's rebase style: replay, then fast-forward."
simplifies: "The old commits are drawn where they were; Git keeps them only while something (the branch, a reflog) still points at them."
stage:
  nodes:
    c6: {at: [40, 140], icon: "📸", label: "c6f51a9"}
    b48: {at: [260, 40], icon: "📸", label: "48ac363 banner"}
    n72: {at: [500, 40], icon: "📸", label: "7241b34 r3 peer"}
    n1b: {at: [740, 40], icon: "📸", label: "1b0e910 r2 hostname"}
    p43: {at: [260, 240], icon: "📸", label: "4380aa6 (old)"}
    p35: {at: [500, 240], icon: "📸", label: "35ae519 (old)"}
  links: [c6-b48, b48-n72, n72-n1b, c6-p43, p43-p35]
start:
  ports: {b48:n72: {text: main, tone: ok}}
  links: {b48:n72: blocked, n72:n1b: blocked}
tables:
  "the branch's commits":
    columns: [change, before, after rebase]
    rows:
      - [r3 peer, 4380aa6, ""]
      - [r2 hostname, 35ae519, ""]
simulate:
  - caption: "Git finds where the branch split off (c6f51a9) and saves each of its commits' changes."
    send: [{from: p43, to: c6, label: "save changes", color: "#1c7ed6"}]
  - caption: "It applies the first change on top of 48ac363. Same change, new parent, so a new commit: 7241b34."
    send: [{from: b48, to: n72, label: "replay", color: "#1c7ed6"}]
    links: {b48:n72: up}
    tables: {"the branch's commits": {set: [[r3 peer, 4380aa6, 7241b34]]}}
  - caption: "Then the second change on top of that: 1b0e910."
    send: [{from: n72, to: n1b, label: "replay", color: "#1c7ed6"}]
    links: {n72:n1b: up}
    tables: {"the branch's commits": {set: [[r2 hostname, 35ae519, 1b0e910]]}}
  - caption: "main is an ancestor of 1b0e910 now, so it fast-forwards there. No merge commit; the history is one straight line."
    send: [{from: b48, to: n72, label: fast-forward, color: "#2b8a3e"}]
    ports: {b48:n72: null, n1b:n72: {text: main, tone: ok}}
  - caption: "The old commits are reachable from nothing in main. Anyone who built on 4380aa6 has a commit main no longer contains; that is why shared branches are never rebased."
    ports: {p43:c6: {text: unreachable, tone: muted}, p35:p43: {text: unreachable, tone: muted}}
```

### Fast-forward only

`fast-forward-only` merges only when `main` hasn't moved since the branch split off. Here it had, so
`git merge --ff-only add-r3-peer` refuses: "Not possible to fast-forward, aborting.", exit status 128. The
author first brings the branch up to date (Gitea can update a pull request's branch by rebasing it, its
`rebase-update-only` action), and then the fast-forward works. Nothing is made at merge time: `main` ends
up at exactly the commit the branch had, the one the checks ran on.

```show
title: "Fast-forward only: refused, updated, accepted"
text: "main moved after the branch was made. Step through the refusal and the fix."
simplifies: "One commit on the branch for clarity; the update by rebase works as in the card above."
stage:
  nodes:
    c6: {at: [40, 140], icon: "📸", label: "c6f51a9"}
    b48: {at: [300, 40], icon: "📸", label: "48ac363 banner"}
    old: {at: [300, 240], icon: "📸", label: "4380aa6 r3 peer"}
    new: {at: [560, 40], icon: "📸", label: "7241b34 r3 peer"}
  links: [c6-b48, c6-old, b48-new]
start:
  ports: {b48:c6: {text: main, tone: ok}, old:c6: {text: branch, tone: info}}
  links: {b48:new: blocked}
tables:
  "merge attempt":
    columns: [try, result]
    rows: []
simulate:
  - caption: "main's tip, 48ac363, is not an ancestor of the branch's tip, 4380aa6. A fast-forward would lose the banner commit, so Git refuses."
    send: [{from: b48, to: c6, label: "--ff-only", color: "#c92a2a", drop: "not possible"}]
    tables: {"merge attempt": {set: [["1", "refused, exit 128"]]}}
  - caption: "The branch is updated by rebase: its change is replayed on top of 48ac363 as 7241b34."
    send: [{from: b48, to: new, label: "rebase", color: "#1c7ed6"}]
    links: {b48:new: up}
    ports: {old:c6: {text: old, tone: muted}, new:b48: {text: branch, tone: info}}
  - caption: "Now main is an ancestor of the branch's tip, and the fast-forward moves main to 7241b34. No new commit is made at merge time."
    send: [{from: b48, to: new, label: fast-forward, color: "#2b8a3e"}]
    ports: {b48:c6: null, new:b48: {text: "main, branch", tone: ok}}
    tables: {"merge attempt": {set: [["2", "fast-forward to 7241b34"]]}}
```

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
question: "Pull request #1 was rebased and merged. Ben still has his old branch with 4380aa6 and adds a commit on top. What has he got?"
choices:
  - text: "A branch based on commits that aren't in main, whose changes are in main under other hashes"
    correct: true
    why: "Rebasing made 7241b34 and 1b0e910; his branch still holds the originals, so he should start again from main."
  - text: "A branch that is now part of main, since its commits were merged"
    why: "The merged commits are copies with new hashes; his originals are not reachable from main."
  - text: "Nothing: Git deleted the old commits when the rebase finished"
    why: "Git keeps commits while anything points at them; his branch still does."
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
tree changes introduced by commits that are not ancestors of the previously reverted merge." So if Ben
fixes his branch and merges it again, Git sees his first two commits as already merged and brings in only
the new fix. The peer lines don't come back. Git's how-to on reverting a faulty merge gives the way out:
"first revert the previous revert", then merge the fix.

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
puts everything back. The right form may be either line, or a third line that keeps both facts. Git
decides by lines of text, not by what a router will do with them, so a person must choose, and the
resolution is part of what a reviewer should read.

```show
title: "Two edits to one line: a conflict"
text: "Ana and Ben both change r1's eth1 description, then the branches meet."
simplifies: "One file and one conflicting line; the index's three stages (base, ours, theirs) are left out."
stage:
  nodes:
    base: {at: [60, 140], icon: "📄", label: "base: to-r2"}
    ana: {at: [320, 40], icon: "👤", label: "main: Ana's edit"}
    ben: {at: [320, 240], icon: "👤", label: "branch: Ben's edit"}
    out: {at: [600, 140], icon: "📄", label: r1.conf after merge}
  links: [base-ana, base-ben, ana-out, ben-out]
tables:
  "eth1 description":
    columns: [version, text]
    rows:
      - [base, to-r2]
simulate:
  - caption: "Ana, on main, changes the description to say which cable it is."
    send: [{from: base, to: ana, label: "edit line 3", color: "#1c7ed6"}]
    tables: {"eth1 description": {set: [[main, "r2 via cable C14"]]}}
  - caption: "Ben, on his branch, changes the same line to say the speed."
    send: [{from: base, to: ben, label: "edit line 3", color: "#1c7ed6"}]
    tables: {"eth1 description": {set: [[branch, "to-r2 (10G)"]]}}
  - caption: "git merge ben: both sides changed line 3 since the base, so Git can't pick. It writes both, between conflict markers, and stops."
    send: [{from: ana, to: out, label: "ours", color: "#c92a2a"}, {from: ben, to: out, label: "theirs", color: "#c92a2a"}]
    ports: {out:ana: {text: CONFLICT, tone: bad}}
    tables: {"eth1 description": {set: [[merged, "<<<<<<< both >>>>>>>"]]}}
  - caption: "A person writes the line that is right, here one with both facts, then git add and git commit finish the merge. That resolution is part of the change to review."
    ports: {out:ana: {text: resolved, tone: ok}}
    tables: {"eth1 description": {set: [[merged, "r2 via cable C14 (10G)"]]}}
```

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

- [git-diff](https://git-scm.com/docs/git-diff): the `diff --git` header, the `index` line with blob names and mode, 3 lines of context by default (`-U`), `git diff A...B` "is equivalent to `git diff $(git merge-base A B) B`" (reading a diff).
- [GNU Diffutils manual: Detailed Description of Unified Format](https://www.gnu.org/software/diffutils/manual/html_node/Detailed-Unified.html): the `---`/`+++` header, hunk ranges written as start,count, and the space, `+` and `-` line prefixes (reading a diff).
- [gitattributes: Defining a custom hunk-header](https://git-scm.com/docs/gitattributes): by default the text after `@@` is "a line that begins with an alphabet, an underscore or a dollar sign" (reading a diff).
- [Gitea source, models/repo/git.go](https://github.com/go-gitea/gitea/blob/main/models/repo/git.go): the merge styles `merge`, `rebase`, `rebase-merge`, `squash`, `fast-forward-only`, `manually-merged`, and `rebase-update-only` for updating a pull request's branch by rebase (merge styles).
- [Gitea documentation: Configuration Cheat Sheet](https://docs.gitea.com/administration/config-cheat-sheet): `[repository.pull-request]` `DEFAULT_MERGE_STYLE`, default `merge` (merge styles).
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): Disable force push, Block merge if the pull request is outdated (merge styles).
- [git-merge](https://git-scm.com/docs/git-merge): `--ff`, `--no-ff`, `--ff-only` ("refuse to merge and exit with a non-zero status"), `--squash` ("as if a real merge happened (except for the merge information)"), merge commits with both branches as parents, conflict markers, `git merge --abort` (merge styles, conflicts).
- [Pro Git, §3.6 Rebasing](https://git-scm.com/book/en/v2/Git-Branching-Rebasing): replaying commits, "similar but different" new commits, the same end snapshot as a merge, "Do not rebase commits that exist outside your repository and that people may have based work on", history as a record against history as a story (rebase).
- [git-branch](https://git-scm.com/docs/git-branch): `--merged` lists branches "whose tips are reachable" (squash).
- [git-log](https://git-scm.com/docs/git-log): `--first-parent`, `--graph`, `--oneline` (what each style shows).
- [git-revert](https://git-scm.com/docs/git-revert): reverting several commits, `-m parent-number`, and "Reverting a merge commit declares that you will never want the tree changes brought in by the merge" (undoing).
- [Git how-to: revert a faulty merge](https://github.com/git/git/blob/master/Documentation/howto/revert-a-faulty-merge.adoc): re-merging after a revert means "you would want to first revert the previous revert" (undoing).
- Every `git log --graph`, `git diff`, conflict and `--ff-only` output in this lesson was measured with Git 2.50.1 on a small example repository made for it.
