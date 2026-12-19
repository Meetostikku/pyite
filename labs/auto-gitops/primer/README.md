# A change as a reviewed diff: why infrastructure goes through Git

## Before you start

- `bash-git`: commits, branches, a fast-forward merge, and a clone and push over Secure Shell (SSH). This
  module builds on it and doesn't teach those again.
- `py-primer`: why a task belongs in a script, and what structured data is. Helpful, not required.

## The big picture

A router's configuration is text. Text can live in Git, and once it does, a change to the network can be
handled like a change to a program: written on a branch, shown to a colleague as a **diff** (the lines
removed and added), approved, merged, and only then applied. Afterwards the history says what changed,
who wrote it, who approved it and why.

This module teaches that way of working, which people call GitOps: Git as the place where every change
to the infrastructure is proposed, reviewed and recorded. The labs run their own Git server, Gitea,
inside the lab, so nothing leaves it. This reading lesson has nothing to run; it explains the ideas the
labs use.

```mermaid
flowchart TD
  P["gitops-primer<br/>(this lesson)"] --> R["gitops-reading-review<br/>reading a diff, merge styles"]
  R --> A["gitops-repo-push<br/>push the repo, protect main, open a pull request"]
  A --> B["gitops-repo-review<br/>review, request a change, merge"]
  B --> C["gitops-repo-hooks<br/>pre-commit with yamllint and a render test"]
  C --> D["gitops-repo-secrets<br/>a leaked key: rotate, rewrite, prevent"]
  D --> T["gitops-troubleshooting<br/>three tickets"]
```

## Concepts for this lesson

- **Diff.** The difference between two versions of a file, written as the lines removed (`-`) and the
  lines added (`+`), with a few unchanged lines around them for context.
- **Remote.** Another copy of the repository that you push to and fetch from. In `bash-git` it was a
  bare repository on `srv1`; here it is a repository on a Git server.
- **Forge.** A Git server with a web interface around it: user accounts, permissions, pull requests and
  reviews. Gitea is the one in these labs; hosted services offer the same ideas.
- **Pull request.** A request, made on the forge, to merge one branch into another, usually a work branch
  into `main`. It shows the diff, collects comments and approvals, and has a Merge button.
- **Review.** A colleague reads the pull request's diff and either comments, asks for changes, or approves.
- **Protected branch.** A branch the forge guards with rules: who may push to it, how many approvals a
  merge needs, whether its history may be rewritten.
- **Hook.** A program Git runs at a fixed moment, such as just before it makes a commit. If the program
  fails, Git stops that step.
- **Secret.** Anything that grants access: a password, a private key, an Application Programming
  Interface (API) token. A secret must never be committed.

## Why a change should be a diff someone has read

A Thursday-night story, made up for this lesson. Ben logs in to router `r1` and adds a Border Gateway
Protocol (BGP) peer to `r3`. He types the remote Autonomous System (AS) number from memory, and gets one
digit wrong. The peer never comes up, and on Friday morning nobody knows that anything changed: the
router's running configuration shows the new lines, but not who typed them, when, or why.

Now the same change through Git. Ben edits `routers/r1.conf` in the router-config repository on a
branch, commits it, and asks Ana to review. What Ana sees is the diff:

```text
 router bgp 65001
  bgp router-id 10.255.0.1
  neighbor 10.0.1.1 remote-as 65002
  neighbor 10.0.1.1 description r2
+ neighbor 10.0.2.1 remote-as 65003
+ neighbor 10.0.2.1 description r3
  !
```

Two added lines, with the lines around them for context. A reviewer reading two lines catches a wrong AS
number far more easily than anyone reading a whole running configuration. Once the change is merged, the
commit keeps the answers to the questions an incident asks: which lines, by whom, when, and, if the
message is good, why. `gitops-reading-review` reads a diff like this one line by line.

The commit message carries the *why*. Pro Git's advice: a summary line of about 50 characters or fewer,
a blank line, then a body wrapped at about 72 characters, written in the imperative ("Peer r1 with r3",
not "Peered"), whose body gives "your motivation for the change and contrast its implementation with
previous behavior". "Fix" is not a message. "Peer r1 with r3 over 10.0.2.0/31 for the second uplink;
until now r1 only had r2" is one.

```show
title: The same change, typed and reviewed
text: "Ben adds a BGP peer on r1. Watch what is known afterwards, each way."
simplifies: "The story is made up; the forge, the branch and the apply step are one arrow each. How main reaches r1 is one arrow; in the gitops-repo labs the routers apply main themselves."
stage:
  nodes:
    ben: {at: [60, 140], icon: "👤", label: Ben}
    r1: {at: [520, 40], kind: router}
    repo: {at: [300, 240], icon: "📚", label: router-config repo}
    ana: {at: [560, 240], icon: "👤", label: Ana (reviewer)}
  links: [ben-r1, ben-repo, repo-ana, repo-r1]
tables:
  "what is known on Friday":
    columns: [question, typed on r1, through Git]
    rows: []
simulate:
  - caption: "Typed: Ben logs in to r1 and adds the peer, with one digit of the AS number wrong. The router accepts it; nothing checks what he meant."
    send: [{from: ben, to: r1, label: "remote-as 65030", color: "#e8590c"}]
    ports: {r1:ben: {text: peer down, tone: bad}}
  - caption: "Friday: the peer is down. The configuration shows the lines, but not who added them, when, or why. Someone has to ask around."
    tables: {"what is known on Friday": {set: [[who, unknown, ""], [why, unknown, ""]]}}
  - caption: "Through Git: Ben commits the same edit on a branch with a message saying why, and asks Ana to review the diff."
    send: [{from: ben, to: repo, label: "commit + push branch", color: "#1c7ed6"}]
    ports: {r1:ben: null}
  - caption: "Ana reads two added lines, not a whole configuration, and spots the AS number that doesn't match r3. She asks for a change."
    send: [{from: repo, to: ana, label: "the diff", color: "#1c7ed6"}, {from: ana, to: repo, label: "request changes", color: "#c92a2a", at: 0.7}]
  - caption: "Ben fixes the line and pushes again; Ana approves; the change is merged into main and only then applied to r1. The peer comes up."
    send: [{from: repo, to: r1, label: "apply main", color: "#2b8a3e"}]
    ports: {r1:repo: {text: peer up, tone: ok}}
    tables: {"what is known on Friday": {set: [[who, unknown, "Ben wrote, Ana approved"], [why, unknown, "the commit message"]]}}
```

```quiz
question: "Ben's commit message is \"fix\". The diff is right and Ana approves it. A month later, what can't the history tell an engineer?"
choices:
  - text: "Why the change was made, so nobody can tell whether it is still needed"
    correct: true
    why: "The diff says what changed and the commit says who and when; only the message says why, which is what a later engineer needs before touching it again."
  - text: "Which lines changed"
    why: "The diff is in the commit whatever the message says: git show prints it."
  - text: "Who made it"
    why: "Every commit records its author and the time, whatever the message says."
```

## The forge and the pull request

In `bash-git` the shared repository was a bare repository on a server, reached over SSH. Anyone who could
log in could push, and there was nowhere to discuss a change before it landed. A **forge** adds that
place. Gitea, the one in these labs, describes itself as "a painless, self-hosted, all-in-one software
development service". It is open source (MIT licence), and it runs inside the lab, on a node called
`git`.

A **pull request** is how a change asks to land. The flow, as Gitea's documentation describes it:

1. The author commits on a branch and pushes the branch to the forge.
2. On the forge, the author opens a pull request: this branch, into `main`, with a title and a
   description.
3. Reviewers are notified. Each can **comment** (on the whole change or on one line of the diff),
   **request changes**, or **approve**.
4. The author answers by pushing more commits to the same branch. The pull request updates by itself:
   there is no need to open a new one.
5. Once it is approved, someone with permission merges it. A pull request that shouldn't land is
   closed without merging.

A title starting with `WIP:` or `[WIP]` (work in progress) keeps Gitea from merging it by accident, so
an author can show a draft early.

Who may press Merge, and how many approvals that needs, are the forge's rules, not Git's: Git itself
only knows commits and branches. That is the next section.

```show
title: "Pull request #1, from branch to merge"
text: Step through the life of one pull request on the lab's Gitea.
simplifies: "One reviewer and one fix; notifications and the web pages are left out. The merge here is Gitea's default style, a merge commit."
stage:
  nodes:
    ben: {at: [60, 140], icon: "👤", label: "Ben (author)"}
    git: {at: [320, 140], kind: server, label: "Gitea: router-config"}
    ana: {at: [580, 140], icon: "👤", label: "Ana (reviewer)"}
  links: [ben-git, git-ana]
tables:
  "pull request #1":
    columns: [field, value]
    rows:
      - [branch, "add-r3-peer → main"]
      - [state, "not opened"]
simulate:
  - caption: "Ben pushes his branch add-r3-peer. main on the server doesn't move: a pushed branch is only a proposal."
    send: [{from: ben, to: git, label: "git push -u origin add-r3-peer", color: "#1c7ed6"}]
  - caption: "He opens pull request #1, add-r3-peer into main, and says why in the description. Ana is asked to review."
    send: [{from: git, to: ana, label: "review requested", color: "#1c7ed6"}]
    tables: {"pull request #1": {set: [[state, open], [commits, "1"], [approvals, "0"]]}}
  - caption: "Ana comments on the remote-as line and requests changes. Nothing can be merged by accident while she does."
    send: [{from: ana, to: git, label: "request changes", color: "#c92a2a"}]
    tables: {"pull request #1": {set: [[review, "changes requested"]]}}
  - caption: "Ben fixes the line and pushes a second commit to the same branch. The pull request shows it at once."
    send: [{from: ben, to: git, label: "git push (fix)", color: "#1c7ed6"}]
    tables: {"pull request #1": {set: [[commits, "2"]]}}
  - caption: "Ana reads the new diff and approves."
    send: [{from: ana, to: git, label: approve, color: "#2b8a3e"}]
    tables: {"pull request #1": {set: [[review, approved], [approvals, "1"]]}}
  - caption: "The pull request is merged: main now holds Ben's change, and the merge records that it came from pull request #1."
    tables: {"pull request #1": {set: [[state, merged]]}}
```

```quiz
question: "Ana requested changes on pull request #1. How does Ben get his fix in front of her?"
choices:
  - text: "He commits the fix on add-r3-peer and pushes the branch again; the same pull request shows the new commit"
    correct: true
    why: "A pull request follows its branch: pushing new commits updates it, and the review carries on in one place."
  - text: "He closes #1 and opens a new pull request"
    why: "That works but throws away the discussion; Gitea updates the open pull request when the branch moves."
  - text: "He pushes the fix straight to main"
    why: "That skips the review the pull request was for, and a protected main refuses the push anyway."
```

## Protected branches: rules that make review real

Without rules, a pull request is a polite request. Anyone with write access can still push to `main`
directly, or merge an unreviewed change. A **protected branch** turns the habit into a rule. In Gitea a
rule matches branch names by a pattern (`main`, or `release/*`) and offers, among others, these settings:

| Setting | What it stops |
|---|---|
| **Disable push** | any direct push to the branch: changes must arrive through a pull request |
| **Required approvals** (a number) | a merge with fewer approvals than that |
| **Dismiss stale approvals** | an approval surviving a later commit: new commits that change the content remove it |
| **Block merge on rejected reviews** | a merge while an official reviewer has requested changes |
| **Block merge if the pull request is outdated** | a merge of a branch that is behind `main` |
| **Disable force push** | rewriting the branch's history |
| **Enable status check** | a merge before named automatic checks have passed |
| **Administrators must follow branch protection rules** | the administrator's "force merge" bypass |

A refused push doesn't fail quietly. The forge's server-side hook rejects it with an explanation, and
nothing on the branch changes.

**Stale approvals.** Ana approves at 10:00. At 10:05 Ben pushes one more commit "to tidy up". Without
*Dismiss stale approvals*, the approval still counts, and the merged change is not the one Ana read. With
it, the new commit removes her approval and she reads the change again. This is the rule people forget
and the one that keeps an approval honest.

**Who approves.** By default anyone with write access can approve and merge. Gitea can restrict both: a
*merge allowlist* names who may merge, and *Restrict approvals to allowlisted users or teams* counts only
the approvals of the people named. That is how a team writes down who is allowed to say yes to a
change to the network, instead of leaving it to whoever happens to have write access.

```show
title: "main is protected: the push that bounces"
text: "Rules: push disabled on main, 1 approval required, stale approvals dismissed. Ben tries three things."
simplifies: "One rule set and one reviewer; the server-side hook and the web pages are one arrow each."
stage:
  nodes:
    ben: {at: [60, 140], icon: "👤", label: Ben}
    git: {at: [320, 140], kind: server, label: "Gitea (main protected)"}
    ana: {at: [580, 140], icon: "👤", label: Ana}
  links: [ben-git, git-ana]
tables:
  "pull request #2":
    columns: [field, value]
    rows:
      - [approvals, "0 of 1 needed"]
      - [mergeable, "no"]
simulate:
  - caption: "Ben pushes a commit straight to main. The server's hook refuses it and says main is protected; main is unchanged."
    send: [{from: ben, to: git, label: "git push origin main", color: "#c92a2a", drop: "protected branch"}]
  - caption: "He pushes the same commit on a branch and opens pull request #2. That is allowed: only main is protected."
    send: [{from: ben, to: git, label: "push branch + open #2", color: "#1c7ed6"}]
  - caption: "Ana reads the diff and approves. One approval of one needed: #2 can be merged."
    send: [{from: ana, to: git, label: approve, color: "#2b8a3e"}]
    tables: {"pull request #2": {set: [[approvals, "1 of 1 needed"], [mergeable, "yes"]]}}
  - caption: "Before merging, Ben pushes one more commit to the branch. Dismiss stale approvals removes Ana's approval, because what she approved is no longer what would merge."
    send: [{from: ben, to: git, label: "push one more commit", color: "#e8590c"}]
    tables: {"pull request #2": {set: [[approvals, "0 of 1 needed"], [mergeable, "no"]]}}
  - caption: "Ana reviews the new commit and approves again. Now the change that merges is exactly the change that was read."
    send: [{from: ana, to: git, label: approve, color: "#2b8a3e"}]
    tables: {"pull request #2": {set: [[approvals, "1 of 1 needed"], [mergeable, "yes"]]}}
```

```quiz
question: "main requires one approval, but Dismiss stale approvals is off. Ana approves, then Ben pushes a commit that changes a route-map. What happens?"
choices:
  - text: "The pull request can still be merged with Ana's approval, although she never saw the route-map change"
    correct: true
    why: "Without dismissal an approval stays after new commits, so the merged code can differ from what was reviewed."
  - text: "Gitea refuses Ben's push to his own branch"
    why: "The rules protect main; pushing to the pull request's branch is how an author answers a review."
  - text: "The approval is removed anyway, because the diff changed"
    why: "Only with Dismiss stale approvals turned on; that is what the setting is for."
```

## What the history proves later

A change that went through review leaves a trail: the commits with their authors and messages, and a
pull request on the forge with its discussion and approvals. After an incident, that trail answers the
first questions fast.

Say `r1` lost a BGP peer at 09:10. On the controller, in the repository:

```text
$ git log --oneline --first-parent main
5b5e83e Merge pull request #1: Peer r1 with r3
48ac363 Set the r1 login banner
c6f51a9 Add r1 BGP configuration
```

`--first-parent` follows only the first parent of each merge commit, which is `main` itself, so each
merged pull request shows as one line. `git show 5b5e83e` prints who merged it, when, and the diff it
brought in; the pull request on Gitea shows who approved it and what was said. These outputs were
measured for this lesson with Git 2.50 on a small example repository; the labs print their own.

To undo the change, don't rewrite `main`: other people have already fetched it. Record a new commit that
reverses it. `git revert` "records some new commits" that reverse earlier ones, and the history keeps
both: the change and its undoing. A merge commit has two parents, so Git must be told which side was
`main`: `git revert -m 1 5b5e83e` undoes everything the pull request brought in, relative to its first
parent. The revert goes through a pull request too, like any change. `gitops-reading-review` shows how the
choice of merge style changes this step.

```show
title: "09:10, r1 lost a peer: from alert to revert"
text: "The on-call engineer uses the history, not memory, to find and undo the change."
simplifies: "One merged pull request; the revert's own review and how main is applied to r1 are one arrow each."
stage:
  nodes:
    oncall: {at: [60, 140], icon: "👤", label: on-call engineer}
    repo: {at: [320, 40], icon: "📚", label: router-config (main)}
    git: {at: [320, 240], kind: server, label: "Gitea: pull request #1"}
    r1: {at: [580, 140], kind: router}
  links: [oncall-repo, oncall-git, repo-r1]
tables:
  "what the record says":
    columns: [question, answer]
    rows: []
simulate:
  - caption: "The alert: r1's peer with r3 is down. The engineer asks main what changed recently, one line per merged pull request."
    send: [{from: oncall, to: repo, label: "git log --first-parent", color: "#1c7ed6"}]
    tables: {"what the record says": {set: [[what, "5b5e83e: Peer r1 with r3"]]}}
  - caption: "git show 5b5e83e gives the merge's time and the exact lines it brought in; the commit message says why."
    send: [{from: oncall, to: repo, label: "git show 5b5e83e", color: "#1c7ed6"}]
    tables: {"what the record says": {set: [[who, "Ben wrote it"], [why, "the commit message"]]}}
  - caption: "The pull request on Gitea adds who approved it and what was discussed."
    send: [{from: oncall, to: git, label: "open #1", color: "#1c7ed6"}]
    tables: {"what the record says": {set: [[approved, "Ana, after one fix"]]}}
  - caption: "git revert -m 1 5b5e83e records a new commit that undoes the pull request's change. main's earlier commits are untouched."
    send: [{from: oncall, to: repo, label: "git revert -m 1", color: "#2b8a3e"}]
    tables: {"what the record says": {set: [[undone, "by a new revert commit"]]}}
  - caption: "The revert is reviewed and merged like any change, then applied: r1 is back where it was, and the history shows both the change and its undoing."
    send: [{from: repo, to: r1, label: "apply main", color: "#2b8a3e"}]
    ports: {r1:repo: {text: as before, tone: ok}}
```

```quiz
question: "The bad change is in main, and three colleagues have pulled main since. Why revert instead of resetting main to the commit before it and force-pushing?"
choices:
  - text: "A revert adds a commit and rewrites nothing, so everyone's copy stays valid and the record shows the change and its undoing"
    correct: true
    why: "Rewriting a branch others have fetched leaves their copies with commits main no longer has, and erases the evidence of what happened."
  - text: "A reset can't remove a merge commit"
    why: "It can: a reset moves the branch to any commit. The problem is what that does to everyone else's copy and to the record."
  - text: "Reverting is faster for Git"
    why: "Speed isn't the reason; both are quick. The reason is that shared history isn't rewritten."
```

## Hooks: checks before a commit, and checks that can't be skipped

A reviewer's attention is precious. It shouldn't be spent on a YAML file that doesn't parse or a
template that doesn't render. A machine can catch those, and a **hook** is where Git lets it.

Hooks are programs in the repository's hooks folder (`.git/hooks` by default, or wherever
`core.hooksPath` points). The ones that matter here:

| Hook | Runs | If it fails |
|---|---|---|
| `pre-commit` | on your machine, when `git commit` starts, before the message | no commit is made |
| `commit-msg` | on your machine, with the proposed message | the commit is aborted |
| `pre-push` | on your machine, when `git push` starts | nothing is pushed |
| `pre-receive` | on the server, when a push arrives | none of the pushed branches are updated |

The first three are **client-side**: they run on the author's computer, so the author controls them.
Git's documentation says `pre-commit` "can be bypassed with the `--no-verify` option", and Pro Git
points out that client-side hooks "are **not** copied when you clone a repository". A colleague who clones
the repository has no hooks until they install them. So a client-side hook is a seatbelt the author
chooses to wear: it catches mistakes early and cheaply, but it enforces nothing. Pro Git's advice: "If
your intent with these scripts is to enforce a policy, you'll probably want to do that on the server
side." On a forge that means the protected branch's **status checks**: the merge waits until a check run
by the server side (a pipeline: this subject's continuous integration (CI) module builds one) has passed.

**pre-commit**, the framework, makes client-side hooks easy to share. The hooks are described in a file
that *is* committed, `.pre-commit-config.yaml`, and each person runs `pre-commit install` once, which
writes the hook script to `.git/hooks/pre-commit`. From then on every `git commit` runs the listed
checks, by default "only on the staged contents of files". A hook normally comes from a repository that
pre-commit clones and installs on first use, which needs the internet. The labs have none, so their hooks
use `repo: local` with `language: system` (newer pre-commit releases rename it `unsupported` and keep
`system` as an alias): the hook runs a program already on the machine, such as `yamllint`, and nothing is
downloaded. `pre-commit run --all-files` checks every file, not only the staged ones, which is how you
check a repository the first time.

```show
title: "Three commits, one hook, one server check"
text: "Ben has run pre-commit install; Cara cloned the repository and hasn't. Both commit a YAML file with a broken indent."
simplifies: "One hook (yamllint) and one status check; the pipeline that runs the server-side check is one node."
stage:
  nodes:
    ben: {at: [60, 50], icon: "👤", label: "Ben (hook installed)"}
    hook: {at: [300, 50], icon: "🪝", label: pre-commit hook}
    cara: {at: [60, 250], icon: "👤", label: "Cara (no hook)"}
    git: {at: [560, 150], kind: server, label: "Gitea (status check)"}
  links: [ben-hook, hook-git, cara-git]
tables:
  "what happened":
    columns: [commit, result]
    rows: []
simulate:
  - caption: "Ben runs git commit. The pre-commit hook runs yamllint on the staged file, which fails, and Git makes no commit."
    send: [{from: ben, to: hook, label: "git commit", color: "#c92a2a", drop: "yamllint: exit 1"}]
    tables: {"what happened": {set: [[Ben's first, "refused on his machine"]]}}
  - caption: "Ben fixes the indent and commits again. The hook passes, the commit is made, and he pushes it."
    send: [{from: ben, to: hook, label: "git commit", color: "#2b8a3e"}, {from: hook, to: git, label: "push", color: "#1c7ed6", at: 0.7}]
    tables: {"what happened": {set: [[Ben's second, "committed and pushed"]]}}
  - caption: "Cara's clone came without hooks, because hooks are not copied by a clone. Her broken file is committed and pushed without a word."
    send: [{from: cara, to: git, label: "push (no hook ran)", color: "#e8590c"}]
    tables: {"what happened": {set: [[Cara's, "pushed, broken"]]}}
  - caption: "On the forge, her pull request's status check runs yamllint again and fails. main requires that check, so the merge is blocked until she fixes it."
    ports: {git:cara: {text: check failed, tone: bad}}
    tables: {"what happened": {set: [[Cara's, "pushed; merge blocked by the check"]]}}
```

```quiz
question: "The team wants no YAML that fails yamllint to ever reach main. Is a pre-commit hook enough?"
choices:
  - text: "No: anyone can skip it with --no-verify or never install it, so the rule needs a server-side check that main's protection requires"
    correct: true
    why: "Client-side hooks are a convenience the author controls; enforcement has to happen where the author can't switch it off."
  - text: "Yes, because .pre-commit-config.yaml is committed, so every clone runs it"
    why: "The configuration is committed, but the hook itself is installed only when each person runs pre-commit install."
  - text: "Yes, if the hook is placed in .git/hooks on the server"
    why: "A pre-commit hook runs where the commit is made, on the author's machine; the server sees pushes, which is what pre-receive and status checks act on."
```

## Secrets: why deleting the file is not enough

The worst thing to commit is a secret. A router password, an SSH private key, a NetBox API token in
`vars.yml`: once it is committed and pushed, every clone has it.

Deleting the file in a new commit doesn't remove it. The new commit's snapshot lacks the file, but the
earlier commit still has it, and Git keeps every commit. In the example repository for this lesson,
after "Remove vars.yml":

```text
$ git log --oneline -S 0123456789abcdef
61fdd3a Remove vars.yml
b1e6313 Add inventory variables
$ git show b1e6313:vars.yml
netbox_token: 0123456789abcdef0123456789abcdef01234567
```

`git log -S <string>` lists the commits that add or remove that string: the one that leaked it and the
one that deleted it. `git show <commit>:<path>` prints the file as it was in that commit. Anyone with a
clone can do the same. (The token is a made-up example.)

The response, in this order:

1. **Rotate first.** Make a new secret and revoke the old one at the system it opens. GitHub's guide on
   removing sensitive data puts this first: once the old secret can't be used, the leak is closed, whatever
   the history still holds.
2. **Rewrite the history** to take the secret out of every commit. Git's own `git filter-branch` page warns
   against itself and recommends `git filter-repo` instead. Rewriting changes the hash of the commit that
   leaked and of every commit after it.
3. **Force-push the rewritten branches.** A protected branch forbids exactly this, so an administrator
   allows it for this one push and turns protection back on.
4. **Have everyone re-clone.** Old clones still hold the old commits, and a merge from one of them can
   bring the secret back. Old commits can also live on in a repository's reflog and backup refs until
   those expire and are garbage-collected (Git's `git filter-branch` page lists the steps); a fresh clone
   doesn't have them.
5. **Prevent the next one.** List secret files in `.gitignore`, which only affects files not yet tracked
   (Git's documentation: "Files already tracked by Git are not affected"; `git rm --cached` stops tracking
   one). Keep secrets out of the repository altogether, encrypted or in a secrets store (Ansible Vault,
   in the next module). Add a pre-commit hook that refuses a commit containing a private key, and the same
   check on the server.

```show
title: "A token leaked: the response, in order"
text: "Ben pushed vars.yml with the NetBox API token in it, then deleted the file in a second commit."
simplifies: "One secret, one other clone; the rewrite tool and the force-push are one step each. The token is a made-up example."
stage:
  nodes:
    ben: {at: [60, 140], icon: "👤", label: Ben}
    git: {at: [320, 140], kind: server, label: "Gitea: router-config"}
    cara: {at: [580, 40], icon: "📁", label: "Cara's clone"}
    nb: {at: [580, 240], kind: server, label: "NetBox (the API)"}
  links: [ben-git, git-cara, ben-nb]
tables:
  "where the old token is":
    columns: [place, holds it, works]
    rows:
      - [main's latest commit, "no", "yes"]
      - [main's history, "yes", "yes"]
      - [Cara's clone, "yes", "yes"]
simulate:
  - caption: "Deleting vars.yml in a new commit changed only the latest snapshot. git log -S finds the commit that added the token, and anyone with a clone can read it."
    send: [{from: git, to: cara, label: "fetch: history included", color: "#c92a2a"}]
  - caption: "Step 1, rotate: Ben makes a new token in NetBox and revokes the old one. From now on the leaked token opens nothing, wherever it is."
    send: [{from: ben, to: nb, label: "new token, revoke old", color: "#2b8a3e"}]
    tables: {"where the old token is": {set: [[main's latest commit, "no", "no"], [main's history, "yes", "no"], [Cara's clone, "yes", "no"]]}}
  - caption: "Step 2 and 3: git filter-repo rewrites the history without the token, and an administrator allows one force-push to replace main on Gitea."
    send: [{from: ben, to: git, label: "force-push rewritten main", color: "#e8590c"}]
    tables: {"where the old token is": {set: [[main's history, "no", "no"]]}}
  - caption: "Step 4: Cara's clone still holds the old commits. She clones again instead of merging, so the secret can't come back."
    send: [{from: git, to: cara, label: "fresh clone", color: "#2b8a3e"}]
    tables: {"where the old token is": {set: [[Cara's clone, "no", "no"]]}}
  - caption: "Step 5: vars.yml goes in .gitignore, the token lives outside the repository, and a hook plus a server check refuse the next secret."
    ports: {git:ben: {text: protected again, tone: ok}}
```

```quiz
question: "A private key was pushed an hour ago. What comes first?"
choices:
  - text: "Revoke that key and issue a new one, then clean the history"
    correct: true
    why: "Anyone may already have fetched it; only revoking makes the leaked copy useless, wherever it is."
  - text: "Delete the file in a new commit and push"
    why: "The key stays in the earlier commit, and git log -S finds it in seconds."
  - text: "Rewrite the history with git filter-repo and force-push"
    why: "That's step 2: clones made in the last hour still hold the key, so it must stop working first."
```

## Check your understanding

1. A colleague says "the change is on the router, so the router is the record". What does a merged pull
   request record that the router's configuration doesn't?

   <details class="deeper"><summary>Answer</summary>

   Who wrote the change, when, why (the commit message), who reviewed and approved it and what they said,
   and the exact lines added and removed. The router holds only the result.

   </details>

2. `main` requires one approval. Which other two rules stop a change nobody reviewed from landing?

   <details class="deeper"><summary>Answer</summary>

   *Disable push*, so nobody can push to `main` directly, and *Dismiss stale approvals*, so a commit pushed
   after an approval removes it. *Disable force push* also stops anyone replacing `main`'s history.

   </details>

3. Why does a status check on the forge enforce a rule that a pre-commit hook can't?

   <details class="deeper"><summary>Answer</summary>

   The hook runs on the author's machine, is not copied by a clone, and can be skipped with
   `--no-verify`. The status check runs on the server side, and a protected branch refuses the merge until
   it passes.

   </details>

4. An API token was committed and then deleted in the next commit. Put these in order: re-clone, rotate
   the token, force-push, rewrite the history, add a hook.

   <details class="deeper"><summary>Answer</summary>

   Rotate the token, rewrite the history, force-push, have everyone re-clone, then add the hook (and a
   server-side check) so it doesn't happen again.

   </details>

## Where you'll see this

- `gitops-reading-review`: reading a diff, the five merge styles and the history each leaves.
- `gitops-repo-push`: push the router-config repository to the lab's Gitea, protect `main`, open a pull request.
- `gitops-repo-review`: review a colleague's pull request, request a change, merge it, and read the history.
- `gitops-repo-hooks`: pre-commit hooks with yamllint and a template render test.
- `gitops-repo-secrets`: a key leaked into the history: find it, rotate it, rewrite it out, prevent the next one.
- `gitops-troubleshooting`: three tickets with hidden faults.
- `bash-git`: commits, branches and a push over SSH, which this module builds on.

## Reference

- [Pro Git, §5.2 Contributing to a Project, Commit Guidelines](https://git-scm.com/book/en/v2/Distributed-Git-Contributing-to-a-Project): the summary line of about 50 characters, the blank line, the body wrapped at about 72, the imperative mood, "your motivation for the change and contrast its implementation with previous behavior" (why a change should be a diff).
- [Gitea documentation](https://docs.gitea.com/): "a painless, self-hosted, all-in-one software development service", MIT licence (the forge).
- [Gitea documentation: Pull Request](https://docs.gitea.com/usage/pull-request): creating a pull request from a branch, reviewers who comment, request changes or approve, new pushes updating the pull request, closing without merging, the `WIP:` and `[WIP]` prefixes (the forge and the pull request).
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): branch name patterns, Disable push, the merge allowlist, Required approvals, Restrict approvals to allowlisted users or teams, Dismiss stale approvals, Block merge on rejected reviews, Block merge if the pull request is outdated, Disable force push, status checks, Administrators must follow branch protection rules, pushes rejected by the server-side hook with an explanation (protected branches).
- [git-log](https://git-scm.com/docs/git-log): `--first-parent`, `--oneline`, `-S<string>` (what the history proves; secrets).
- [git-revert](https://git-scm.com/docs/git-revert): records new commits that reverse earlier ones; `-m parent-number` for a merge commit (what the history proves).
- [githooks](https://git-scm.com/docs/githooks): the hooks directory and `core.hooksPath`; `pre-commit` and `commit-msg` bypassed by `--no-verify`; `pre-push`; `pre-receive` updating none of the refs when it fails (hooks).
- [Pro Git, §8.3 Git Hooks](https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks): client-side hooks "are **not** copied when you clone a repository"; enforce a policy on the server side (hooks).
- [pre-commit](https://pre-commit.com/): `pre-commit install`, `.pre-commit-config.yaml`, `repo: local`, `language: system` renamed `unsupported`, staged contents only, `pre-commit run --all-files`, hooks downloaded on first use (hooks).
- [GitHub Docs: Removing sensitive data from a repository](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository): revoke or rotate the secret first; copies in other clones; `git filter-repo`; force-push; collaborators re-clone or rebase, not merge; commit hashes change (secrets).
- [git-filter-branch](https://git-scm.com/docs/git-filter-branch): the warning that recommends `git filter-repo`; old objects kept by `refs/original`, the reflog, until `git reflog expire` and `git gc --prune=now` (secrets).
- [gitignore](https://git-scm.com/docs/gitignore): "Files already tracked by Git are not affected"; `git rm --cached` (secrets).
- The `git log`, `git log -S` and `git show` outputs were measured for this lesson with Git 2.50.1 on a small example repository; the labs print their own.
