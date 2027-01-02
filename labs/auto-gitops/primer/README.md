# A change as a reviewed diff: why infrastructure goes through Git

## Introduction

**What it is, and the problem it solves.** A router's configuration is text. Text can live in Git, and once it does, a change to the network can be
handled like a change to a program: written on a branch, shown to a colleague as a **diff** (the lines
removed and added), approved, merged, and only then applied. Afterwards the history says what changed,
who wrote it, who approved it and why. A change typed straight into a router leaves none of that behind:
the running configuration shows the new lines, but not who typed them, when, or why.

This module teaches that way of working, which people call GitOps: Git as the place where every change
to the infrastructure is proposed, reviewed and recorded.

**Where it came from.** The name comes from Weaveworks, a software company. When Weaveworks described GitOps in 2017, it ran its systems on Amazon Web Services and
Kubernetes (a system that runs software containers across many servers)
([RedMonk, August 2017](https://redmonk.com/jgovernor/oh-hai-gitops-what-is-gitops/)). In December 2017 Alexis
Richardson, Weaveworks' chief executive, put the payoff on a slide: Weaveworks had rebuilt its systems in 45
minutes, because the whole system was described in Git: code, configuration, monitoring rules and dashboards
([Richardson and Denniss, December 2017](https://www.slideshare.net/slideshow/gitops-modern-best-practices-for-high-velocity-app-dev-using-cloud-native-tools/83938715)).
The subsection "Where the name GitOps comes from", in the first section after this one, tells what Weaveworks kept in Git, with a card.

The GitOps Working Group's OpenGitOps project, a Cloud Native Computing Foundation (CNCF)
Sandbox project, released version 1.0.0 of the shared principles on 8 October 2021, "the first full release of the
Principles and Glossary" ([OpenGitOps Documents v1.0.0](https://github.com/open-gitops/documents/releases/tag/v1.0.0)).

**Where it's used today.** Two open-source GitOps tools for Kubernetes have reached the CNCF's highest
maturity level, Graduated: Flux, "continuous delivery solution for Kubernetes", in November 2022
([CNCF: Flux](https://www.cncf.io/projects/flux/)), and Argo, whose tools "do GitOps right", in December 2022
([CNCF: Argo](https://www.cncf.io/projects/argo/)). This module applies the same way of working to routers.

**Where this lesson fits.** This is the first lesson of the GitOps module, and it builds on `bash-git`. The labs run their own Git server, Gitea,
inside the lab, so nothing leaves it. This reading lesson has nothing to run; it explains the ideas the
labs use, in this order:

```mermaid
flowchart TD
  P["gitops-primer<br/>(this lesson)"] --> R["gitops-reading-review<br/>reading a diff, merge styles"]
  R --> A["gitops-repo-push<br/>push the repo, protect main, open a pull request"]
  A --> B["gitops-repo-review<br/>review, request a change, merge"]
  B --> C["gitops-repo-hooks<br/>pre-commit with yamllint and a render test"]
  C --> D["gitops-repo-secrets<br/>a leaked key: rotate, rewrite, prevent"]
  D --> T["gitops-troubleshooting<br/>three tickets"]
```

## Before you start

- `bash-git`: commits as snapshots with parents, branches, a fast-forward merge, and a clone and push over
  Secure Shell (SSH). This module builds on it and doesn't teach those again.
- `py-primer`: why a task belongs in a script, and what structured data is. Helpful, not required.

The examples are router configurations. A Border Gateway Protocol (BGP) *peer*, or neighbor, is another router
that one speaks BGP with to exchange routes. An autonomous system (AS) is a set of routers under one technical
administration, and BGP names it by its AS number
([BGP-4 specification, §1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-1.1)).

## The big picture

Here is one change to a router, followed the Git way from a branch to `main`.

```show
title: "A change to a router, the Git way"
text: "Ben peers r1 with r3. In gitops-reading-review's example repository, follow it from a branch to main."
simplifies: "Short hashes and messages from the example repository; the pull request's comments are left out."
scene:
  type: tree
  layout: graph
  rows: [main, add-r3-peer]
  pins: {main: info, add-r3-peer: ok}
  from: "throwaway run of the lesson's example repo, Git 2.47.3 on pyite/auto"
  nodes:
    - {id: b9f50c6, row: main, label: r1 BGP configuration}
    - {id: 1ab8633, row: main, parents: [b9f50c6], label: r1 login banner}
    - {id: dfc8a22, row: add-r3-peer, parents: [b9f50c6], label: Peer r1 with r3, hidden: true}
    - {id: 654d492, row: add-r3-peer, parents: [dfc8a22], label: Add r2 hostname, hidden: true}
    - {id: b37a170, row: main, parents: [1ab8633, 654d492], label: "Merge #1", hidden: true}
start: {pins: {main: 1ab8633}}
simulate:
  - caption: "The routers' configuration is text in a repository; main is what the routers should run."
    mark: {1ab8633: {text: what runs, tone: info}}
  - caption: "Ben writes the change on a branch, not on main: two commits, each with a message that says why."
    add: [dfc8a22, 654d492]
    pins: {add-r3-peer: 654d492}
  - caption: "He opens a pull request. A colleague reads the diff, the lines removed and added, and approves it."
    mark: {654d492: {text: approved, tone: ok}}
  - caption: "Only then is it merged into main, and only then applied. The history now says what changed, who wrote it, who approved it and why."
    add: [b37a170]
    pins: {main: b37a170}
    mark: {b37a170: {text: "Merge #1", tone: ok}}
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

A Thursday-night story, made up for this lesson. Ben logs in to router `r1` and adds a BGP peer to `r3`. He types the remote AS number from memory, and gets one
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

### Where the name GitOps comes from

Ben's story is made up; the practice has a real origin. In 2017
Weaveworks, a software company, described how it ran operations, and called it GitOps: "operations by pull
request". The whole
system's state was kept under version control in a single Git repository. Operational changes were made
by pull request, diff tools spotted when the live system drifted from the repository and sent an alert,
and Git gave them rollback and an audit log.

**The decision: Git holds the desired state of
everything, and every change to it is a pull request.** If the live system is lost, the repository is
the recipe. This module applies the same rule to routers. The Introduction tells the story behind the card.

The idea soon outgrew one company. The GitOps Working Group's OpenGitOps project wrote the practice down as
four shared principles ([OpenGitOps](https://opengitops.dev/)):

1. The desired state is declarative.
2. It is versioned and immutable, with "a complete version history".
3. Software agents pull it from the source automatically.
4. The agents "continuously observe actual system state and attempt to apply the desired state".

Each principle has a job in the labs that follow: router data in Git, a protected main branch that keeps
the history honest, and an agent on each router that pulls and reconciles.

```show
title: Weaveworks' GitOps, 2017
text: "What Weaveworks kept in Git, and what that bought them (RedMonk, Oh hai GitOps, August 2017; Richardson and Denniss, GitOps slides, December 2017)."
simplifies: The rows are the practices Weaveworks listed in 2017; the tools they used for each are left out. One engineer stands for the team.
stage:
  nodes:
    eng: {at: [40, 130], kind: host, label: engineer}
    git: {at: [250, 40], kind: server, label: Git repository}
    live: {at: [460, 130], kind: cloud, label: live system}
    diff: {at: [250, 230], kind: server, label: diff tool}
  links:
    - eng-git
    - git-live
    - git-diff
    - diff-live
    - eng-diff
tables:
  "the system, in Git":
    columns: [what, how]
    rows: []
simulate:
  - caption: "The whole system's state, code and configuration, lives in one Git repository (RedMonk, 2017)."
    ports: {git:live: {text: code + config, tone: info}}
    tables: {"the system, in Git": {set: [[code and config, one Git repository]]}}
  - caption: "Monitoring rules and dashboards live there too, with the full audit trail Git keeps."
    ports: {git:live: {text: "+ monitoring", tone: info}}
    tables: {"the system, in Git": {set: [[monitoring, rules and dashboards in Git]]}}
  - caption: "Every operational change, major or minor, is a pull request: written, reviewed, merged."
    send:
      - {from: eng, to: git, label: pull request}
      - {from: git, to: live, label: merged change, at: 0.8}
    tables: {"the system, in Git": {set: [[changes, pull requests]]}}
  - caption: "Diff tools compare the live system with Git and alert when they drift apart."
    send:
      - {from: git, to: diff, label: desired state}
      - {from: live, to: diff, label: live state}
      - {from: diff, to: eng, label: drift alert, color: "#e8590c", at: 0.8}
    ports: {diff:eng: {text: drift, tone: warn}}
    tables: {"the system, in Git": {set: [[drift, diff alert]]}}
  - caption: "The payoff on the slide: Weaveworks rebuilt its systems in 45 minutes, because everything they needed was described in Git (Richardson and Denniss, 2017)."
    send: [{from: git, to: live, label: rebuild from Git}]
    ports: {diff:eng: null, live:git: {text: "rebuilt: 45 min", tone: ok}}
    tables: {"the system, in Git": {set: [[rebuild, 45 minutes]]}}
```

## The forge and the pull request

In `bash-git` the shared repository was a bare repository on a server, reached over SSH. Anyone who could
log in could push, and there was nowhere to discuss a change before it landed. A **forge** adds that
place. Gitea, the one in these labs, describes itself as "a painless, self-hosted, all-in-one software
development service". It is open source (MIT license), and it runs inside the lab, on a node called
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

The idea is older than forges. Git itself ships a command, git request-pull, whose manual describes its
job in one line: "Generate a request asking your upstream project to pull changes into their tree." The
request it prints summarizes the changes and "indicates from where they can be pulled"
([git-request-pull](https://git-scm.com/docs/git-request-pull)). The author asks, and the maintainer is
the one who pulls. A forge's pull request has the same shape, and adds a web
page where the diff, the discussion and the approvals sit side by side.

A title starting with `WIP:` or `[WIP]` (work in progress) keeps Gitea from merging it by accident, so
an author can show a draft early.

Who may press Merge, and how many approvals that needs, are the forge's rules, not Git's: Git itself
only knows commits and branches. That is the next section.

```show
title: "Pull request #1, from branch to merge"
text: Step through the life of one pull request, as Git's history records it.
simplifies: "The commits come from a Git run without a forge; the chips use the names Gitea gives a pull request's state and reviews (open, REQUEST_CHANGES, stale, APPROVED, as gitops-repo-review prints them). Notifications and the web pages are left out."
scene:
  type: tree
  layout: graph
  rows: [main, add-r3-peer]
  pins: {main: info, add-r3-peer: ok}
  from: "throwaway run of the example repo, Git 2.47.3 on pyite/auto; review states as Gitea 28.5 names them"
  nodes:
    - {id: b9f50c6, row: main, label: r1 BGP configuration}
    - {id: 41c4576, row: add-r3-peer, parents: [b9f50c6], label: Peer r1 with r3, hidden: true}
    - {id: e494396, row: add-r3-peer, parents: [41c4576], label: "Fix r3's AS number", hidden: true}
    - {id: 305b8ca, row: main, parents: [b9f50c6, e494396], label: "Merge #1", hidden: true}
start: {pins: {main: b9f50c6}}
simulate:
  - caption: "Ben commits the peer on his branch add-r3-peer, with remote-as 65030, and pushes the branch. main doesn't move: a pushed branch is only a proposal."
    add: [41c4576]
    pins: {add-r3-peer: 41c4576}
    mark: {41c4576: {text: remote-as 65030, tone: warn}}
  - caption: "He opens pull request #1, add-r3-peer into main, and says why in the description. Ana is asked to review."
    mark: {41c4576: {text: "pull request #1: open", tone: info}}
  - caption: "Ana comments on the remote-as line, r3 is AS 65003, and requests changes (Gitea calls this review state REQUEST_CHANGES). Nothing can be merged by accident while she does."
    mark: {41c4576: {text: changes requested, tone: bad}}
  - caption: "Ben fixes the line and pushes a second commit to the same branch. The pull request shows it at once; Ana's review is now about an older commit."
    add: [e494396]
    pins: {add-r3-peer: e494396}
    mark: {41c4576: {text: review out of date, tone: muted}, e494396: {text: remote-as 65003, tone: info}}
  - caption: "Ana reads the new diff and approves (APPROVED). Her old review stays on the first commit, marked stale."
    mark: {e494396: {text: approved, tone: ok}}
  - caption: "The pull request is merged with a merge commit: 305b8ca has two parents, main moves to it, and its message records that it came from pull request #1."
    add: [305b8ca]
    pins: {main: 305b8ca}
    mark: {305b8ca: {text: merged, tone: ok}}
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
it, the new commit removes her approval and she reads the change again. Without it, an approval can outlive the change it was
given for.

**Who approves.** By default anyone with write access can approve and merge. Gitea can restrict both: a
*merge allowlist* names who may merge, and *Restrict approvals to allowlisted users or teams* counts only
the approvals of the people named. That is how a team writes down who is allowed to say yes to a
change to the network, instead of leaving it to whoever happens to have write access.

```show
title: "main is protected: the push that bounces"
text: "Rules: push disabled on main, 1 approval required. Step through a direct push, then the same change as a pull request."
simplifies: "The outputs are sam's, on ctl in gitops-repo-push, not Ben's; the approvals and stale approvals are in the text above, not on this card. The pull request's JSON is trimmed after mergeable."
scene: {type: terminal, host: "sam@ctl: routers", prompt: "$", from: "gitops-repo-push, Gitea 28.5 (What happened, Parts 2 and 3)"}
simulate:
  - caption: "A push straight to main. The forge's server-side (pre-receive) hook refuses it and says why; main is unchanged."
    run:
      cmd: git push origin main
      out: |
        remote: error: Not allowed to push to protected branch main
        To http://git:3000/netops/routers.git
         ! [remote rejected] main -> main (pre-receive hook declined)
      hl: {"Not allowed to push to protected branch main": bad, "(pre-receive hook declined)": warn}
  - caption: "The same change on a branch is allowed: only main is protected. Opening the pull request (here through the API) gives it a number. It is open, and it could merge without a conflict (mergeable); whether it may is the rule's question, once someone approves."
    run:
      cmd: git push -u origin r1-customer && curl … -X POST …/pulls
      out: '{"number": 1, "state": "open", "mergeable": true, …}'
      hl: {'"number": 1': info, '"state": "open"': info}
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
b37a170 Merge pull request #1: Peer r1 with r3
1ab8633 Set the r1 login banner
b9f50c6 Add r1 BGP configuration
```

`--first-parent` follows only the first parent of each merge commit, which is `main` itself, so each
merged pull request shows as one line.

`git show --first-parent b37a170` prints who merged it, when, and
the diff it brought in, compared with `main` before it (a plain `git show` of a merge prints no diff when
the merge needed no hand edits); the pull request on Gitea shows who approved it and what was said.

These
outputs were measured for this lesson with Git 2.47.3 on the `pyite/auto` image, on a small example
repository; the labs print their own.

To undo the change, don't rewrite `main`: other people have already fetched it. Record a new commit that
reverses it. `git revert` "records some new commits" that reverse earlier ones, and the history keeps
both: the change and its undoing. A merge commit has two parents, so Git must be told which side was
`main`: `git revert -m 1 b37a170` undoes everything the pull request brought in, relative to its first
parent. The revert goes through a pull request too, like any change. `gitops-reading-review` shows how the
choice of merge style changes this step.

```show
title: "09:10, r1 lost a peer: from alert to revert"
text: "The on-call engineer uses the history, not memory, to find and undo the change."
simplifies: "One merged pull request; the pull request's page on Gitea, the revert's own review and how main is applied to r1 are left out. git show's output is trimmed to its header and file list."
scene:
  - {type: terminal, host: "oncall@ctl: router-config", prompt: "$", from: "throwaway run of the example repo, Git 2.47.3 on pyite/auto"}
  - type: tree
    layout: graph
    rows: [main, add-r3-peer]
    pins: {main: info}
    from: "throwaway run of the example repo, Git 2.47.3 on pyite/auto"
    nodes:
      - {id: b9f50c6, row: main, label: r1 BGP configuration}
      - {id: 1ab8633, row: main, parents: [b9f50c6], label: r1 login banner}
      - {id: dfc8a22, row: add-r3-peer, parents: [b9f50c6], label: Peer r1 with r3}
      - {id: 654d492, row: add-r3-peer, parents: [dfc8a22], label: Add r2 hostname}
      - {id: b37a170, row: main, parents: [1ab8633, 654d492], label: "Merge #1"}
      - {id: 00ed87a, row: main, parents: [b37a170], label: "Revert \"Merge #1\"", hidden: true}
start: {pins: {main: b37a170}}
simulate:
  - caption: "The alert: r1's peer is down. The engineer asks main what changed recently, one line per merged pull request."
    run:
      cmd: git log --oneline --first-parent main
      out: |
        b37a170 Merge pull request #1: Peer r1 with r3
        1ab8633 Set the r1 login banner
        b9f50c6 Add r1 BGP configuration
      hl: {b37a170: warn}
    mark: {b37a170: {text: newest change, tone: warn}}
  - caption: "git show --first-parent gives who merged it, when, and what it changed against main before it: r1.conf and a new r2.conf. The pull request on Gitea adds who approved it."
    run:
      cmd: git show --first-parent --stat b37a170
      out: |
        commit b37a170381e2d87ca5eed1b3dfd65611ef1acc50
        Merge: 1ab8633 654d492
        Author: Ana <ana@example.net>
        Date:   Mon Nov 30 09:05:00 2026 +0100

            Merge pull request #1: Peer r1 with r3

         routers/r1.conf | 2 ++
         routers/r2.conf | 2 ++
         2 files changed, 4 insertions(+)
      hl: {"Merge: 1ab8633 654d492": info, "Author: Ana": info}
  - caption: "git revert -m 1 records a new commit that undoes everything the pull request brought in, against its first parent. main's earlier commits are untouched."
    run:
      cmd: git revert -m 1 --no-edit b37a170
      out: |
        [main 00ed87a] Revert "Merge pull request #1: Peer r1 with r3"
         Date: Mon Nov 30 09:06:00 2026 +0100
         2 files changed, 4 deletions(-)
         delete mode 100644 routers/r2.conf
      hl: {00ed87a: ok}
    add: [00ed87a]
    pins: {main: 00ed87a}
    mark: {b37a170: null, 00ed87a: {text: undoes b37a170, tone: ok}}
  - caption: "The history keeps both, the change and its undoing. The revert is reviewed and merged like any change, then applied to r1."
    run:
      cmd: git log --oneline --first-parent main
      out: |
        00ed87a Revert "Merge pull request #1: Peer r1 with r3"
        b37a170 Merge pull request #1: Peer r1 with r3
        1ab8633 Set the r1 login banner
        b9f50c6 Add r1 BGP configuration
      hl: {00ed87a: ok}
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

A reviewer's attention is precious. It shouldn't be spent on a YAML file (YAML Ain't Markup Language,
the structured text the router data is kept in) that doesn't parse or a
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
the repository has no hooks until they install them.

So a client-side hook is a seatbelt the author
chooses to wear: it catches mistakes early and cheaply, but it enforces nothing. Pro Git's advice: "If
your intent with these scripts is to enforce a policy, you'll probably want to do that on the server
side." On a forge that means the protected branch's **status checks**: the merge waits until a check run
by the server side (a pipeline: this subject's continuous integration (CI) module builds one) has passed.

Why doesn't Git let a team force its hooks on every clone? Git's own list of Frequently Asked Questions (FAQ) answers it: "Git assumes that the user is in control of their local repositories and doesn't try
to prevent this or tattle on the user." The same answer names "the remote repository (i.e., the Git
server), usually in the pre-receive hook or in a continuous integration (CI) system" as "the only safe
place" for a policy ([gitfaq, Hooks](https://git-scm.com/docs/gitfaq)). So your own clone stays
yours, and the team's rules live where the team controls them.

**pre-commit**, the framework, makes client-side hooks easy to share. The hooks are described in a file
that *is* committed, `.pre-commit-config.yaml`, and each person runs `pre-commit install` once, which
writes the hook script to `.git/hooks/pre-commit`. From then on every `git commit` runs the listed
checks, by default "only on the staged contents of files".

A hook normally comes from a repository that
pre-commit clones and installs on first use, which needs the internet. The labs have none, so their hooks
use `repo: local` with `language: system` (newer pre-commit releases rename it `unsupported` and keep
`system` as an alias): the hook runs a program already on the machine, such as `yamllint`, and nothing is
downloaded.

`pre-commit run --all-files` checks every file, not only the staged ones, which is how you
check a repository the first time.

```show
title: "Three commits, one hook, one server check"
text: "Ben has run pre-commit install; Cara cloned the repository and hasn't. Both commit a YAML file with a broken line."
simplifies: "One hook (yamllint). Ben's and Cara's runs are one throwaway run; the server check is the lint job of cicd-pipe-runner, on another repository, standing in for the check on Cara's pull request."
scene:
  type: lanes
  lanes: [{ben: Ben (hook on)}, {cara: Cara (no hook)}]
  slots: [{hook: pre-commit hook}, {commit: git commit}, {push: git push}, {check: server check}, {merge: merge}]
  from: "throwaway pre-commit 4.7.0 run on pyite/auto; server check from cicd-pipe-runner"
simulate:
  - caption: "Ben runs git commit. The pre-commit hook runs yamllint on the staged file: \"syntax error: mapping values are not allowed here\". The hook fails, and Git makes no commit."
    pins: {now: hook}
    mark: {ben.hook: {text: Failed, tone: bad}, ben.commit: {text: no commit, tone: muted}}
  - caption: "Ben fixes the line and commits again. The hook passes, the commit 8d1133a is made, and he pushes it."
    pins: {now: push}
    mark: {ben.hook: {text: Passed, tone: ok}, ben.commit: {text: 8d1133a, tone: ok}, ben.push: {text: 8d1133a, tone: ok}}
  - caption: "Cara's clone came without hooks, because hooks are not copied by a clone: .git/hooks/pre-commit doesn't exist. Her broken file is committed without a word."
    pins: {now: commit}
    mark: {cara.hook: {text: no such file, tone: warn}, cara.commit: {text: 3bc1dca, tone: warn}}
  - caption: "She pushes it: 8d1133a..3bc1dca main -> main. Nothing on her machine stopped it."
    pins: {now: push}
    mark: {cara.push: {text: 8d1133a..3bc1dca, tone: warn}}
  - caption: "On the forge, the required check runs yamllint again and fails: \"pipeline / lint (pull_request): failure\". Gitea refuses the merge: \"Not all required status checks successful\"."
    pins: {now: merge}
    mark: {cara.check: {text: "lint: failure", tone: bad}, cara.merge: {text: refused, tone: bad}}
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

The worst thing to commit is a secret. A router password, an SSH private key, an API token for NetBox (the network
record that a later module teaches) in
`vars.yml`: once it is committed and pushed, every clone has it.

Deleting the file in a new commit doesn't remove it. The new commit's snapshot lacks the file, but the
earlier commit still has it, and Git keeps every commit. In the example repository for this lesson,
after "Remove vars.yml":

```text
$ git log --oneline -S 0123456789abcdef
1bd1164 Remove vars.yml
f24e4b5 Add inventory variables
$ git show f24e4b5:vars.yml
netbox_url: http://netbox:8000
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
   against itself and recommends `git filter-repo` instead, because its "safety and performance issues
   cannot be backward compatibly fixed". Rewriting changes the hash of the commit that
   leaked and of every commit after it.
3. **Force-push the rewritten branches.** A protected branch forbids exactly this, so an administrator
   allows it for this one push and turns protection back on.
4. **Have everyone re-clone.** Old clones still hold the old commits, and a merge from one of them can
   bring the secret back. Old commits can also live on in a repository's reflog (its local record of the
   commits each branch has pointed at) and backup refs until those expire and Git's garbage collection removes the unreachable objects after a grace period ([git-gc](https://git-scm.com/docs/git-gc); Git's `git filter-branch` page lists the steps); a fresh clone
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

```show
title: "The leaked token, in Git's own output"
text: "Steps 1 and 2 of the response at the terminal: find the commits, then rewrite a fresh clone."
simplifies: "The token is a made-up example. Rotating it happens in NetBox and isn't shown; filter-repo's progress lines are trimmed."
scene: {type: terminal, host: "ben@laptop: router-config", prompt: "$", from: "throwaway run of the example repo, Git 2.47.3 and git-filter-repo on pyite/auto"}
simulate:
  - caption: "git log -S lists the commits that add or remove the string: the one that leaked it and the one that deleted the file."
    run:
      cmd: git log --oneline -S 0123456789abcdef
      out: |
        1bd1164 Remove vars.yml
        f24e4b5 Add inventory variables
      hl: {f24e4b5: bad}
  - caption: "Anyone with a clone can print the file as it was in that commit, token included."
    run:
      cmd: git show f24e4b5:vars.yml
      out: |
        netbox_url: http://netbox:8000
        netbox_token: 0123456789abcdef0123456789abcdef01234567
      hl: {"0123456789abcdef0123456789abcdef01234567": bad}
  - caption: "After the token is revoked: in a fresh clone, git filter-repo replaces the token in every commit and removes the origin remote, so nothing is pushed by accident."
    run:
      cmd: git filter-repo --replace-text /w/replace.txt
      out: |
        NOTICE: Removing 'origin' remote; see 'Why is my origin removed?'
                in the manual if you want to push back there.
        Parsed 3 commits
        HEAD is now at a7f51a0 Remove vars.yml
        Completely finished after 0.27 seconds.
      hl: {"Removing 'origin' remote": warn, a7f51a0: info}
  - caption: "Same messages, new hashes from the leaking commit on, and git log -S finds the token nowhere. Old clones still have it, so everyone clones again."
    run:
      cmd: git log --oneline; git log --all --oneline -S 0123456789abcdef
      out: |
        a7f51a0 Remove vars.yml
        bacf37f Add inventory variables
        922a61c Add r1
      hl: {bacf37f: ok, a7f51a0: ok}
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

## Summary

- A change that goes through Git arrives as a diff someone has read. Afterwards the history says which lines changed, who wrote them, who approved them and, if the commit message is good, why.
- GitOps means that Git holds the desired state and every change to it is a pull request. In its full form, software agents pull that state and keep applying it.
- A pull request follows its branch: the author answers a review by pushing more commits, and the same pull request shows them.
- Protected-branch rules turn review from a habit into a requirement. They can refuse direct pushes, require approvals, and remove an approval when a later commit changes the content.
- To undo a merged change, record a revert. It adds a commit and rewrites nothing, so everyone's copy stays valid and the history shows both the change and its undoing.
- A client-side hook catches mistakes early, but the author can skip it or never install it. A rule that must hold needs a check on the server side.
- Deleting a committed secret in a new commit doesn't remove it from the history. Rotate it first, then rewrite the history, force-push, have everyone re-clone, and add a check against the next one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Diff | the lines removed and added between two versions of a file, with a few unchanged lines for context | Concepts for this lesson |
| GitOps | Git as the place where every change to the infrastructure is proposed, reviewed and recorded | Introduction |
| Forge | a Git server with a web interface around it: accounts, permissions, pull requests and reviews | Concepts for this lesson |
| Pull request | a request, made on the forge, to merge one branch into another, usually into main | Concepts for this lesson |
| Review | a colleague reads the diff and comments, asks for changes, or approves | Concepts for this lesson |
| Protected branch | a branch the forge guards with rules about pushes, approvals and rewriting history | Concepts for this lesson |
| Stale approval | an approval given before a later commit changed what was approved | Protected branches: rules that make review real |
| Revert | a new commit that reverses an earlier one, with both kept in the history | What the history proves later |
| Client-side hook | a program Git runs on the author's own computer, which the author controls | Hooks: checks before a commit, and checks that can't be skipped |
| Status check | an automatic check on the server side that must pass before a protected branch accepts a merge | Hooks: checks before a commit, and checks that can't be skipped |
| Secret | anything that grants access: a password, a private key, an API token | Concepts for this lesson |
| Rotate | make a new secret and revoke the old one at the system it opens | Secrets: why deleting the file is not enough |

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

- James Governor, ["Oh hai GitOps. What is GitOps?"](https://redmonk.com/jgovernor/oh-hai-gitops-what-is-gitops/), RedMonk, 8 August 2017: Weaveworks' "GitOps", operations by pull request; the whole system state in one Git repository, diff tools that detect divergence and alert, rollback and audit logs through Git (Introduction).
- Alexis Richardson (Weaveworks) and William Denniss (Google), ["GitOps: Modern best practices for high velocity app dev using cloud native tools"](https://www.slideshare.net/slideshow/gitops-modern-best-practices-for-high-velocity-app-dev-using-cloud-native-tools/83938715), slides, December 2017: "How did Weaveworks rebuild our systems in 45 mins?", code, config, monitoring rules and dashboards in Git, changes as pull requests, diff alerts (Introduction).
- [RFC 4271: A Border Gateway Protocol 4 (BGP-4)](https://www.rfc-editor.org/rfc/rfc4271.html#section-1.1), §1.1: what an autonomous system is, and BGP peers (Before you start).
- [Pro Git, §5.2 Contributing to a Project, Commit Guidelines](https://git-scm.com/book/en/v2/Distributed-Git-Contributing-to-a-Project): the summary line of about 50 characters, the blank line, the body wrapped at about 72, the imperative mood, "your motivation for the change and contrast its implementation with previous behavior" (why a change should be a diff).
- [Gitea documentation](https://docs.gitea.com/): "a painless, self-hosted, all-in-one software development service", MIT license (the forge).
- [Gitea documentation: Pull Request](https://docs.gitea.com/usage/pull-request): creating a pull request from a branch, reviewers who comment, request changes or approve, new pushes updating the pull request, closing without merging, the `WIP:` and `[WIP]` prefixes (the forge and the pull request).
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): branch name patterns, Disable push, the merge allowlist, Required approvals, Restrict approvals to allowlisted users or teams, Dismiss stale approvals, Block merge on rejected reviews, Block merge if the pull request is outdated, Disable force push, status checks, Administrators must follow branch protection rules, pushes rejected by the server-side hook with an explanation (protected branches).
- [git-log](https://git-scm.com/docs/git-log): `--first-parent`, `--oneline`, `-S<string>` (what the history proves; secrets).
- [OpenGitOps Documents v1.0.0](https://github.com/open-gitops/documents/releases/tag/v1.0.0), release notes, GitHub, 8 October 2021: "the first full release of the Principles and Glossary by the GitOps Working Group"; OpenGitOps as a CNCF Sandbox project of that group (Introduction).
- [CNCF: Flux](https://www.cncf.io/projects/flux/): Graduated on 30 November 2022; "Open and extensible continuous delivery solution for Kubernetes" (Introduction).
- [CNCF: Argo](https://www.cncf.io/projects/argo/): Graduated on 6 December 2022; "Kubernetes-native tools to run workflows, manage clusters, and do GitOps right" (Introduction).
- [OpenGitOps: GitOps Principles](https://opengitops.dev/): declarative; versioned and immutable, with "a complete version history"; pulled automatically; continuously reconciled (where the name GitOps comes from).
- [git-request-pull](https://git-scm.com/docs/git-request-pull): "Generate a request asking your upstream project to pull changes into their tree", the summary and where the changes "can be pulled" (the forge and the pull request).
- [gitfaq, Hooks](https://git-scm.com/docs/gitfaq): "Git assumes that the user is in control of their local repositories"; the server's pre-receive hook or a CI system as "the only safe place" for a policy (hooks).
- [git-revert](https://git-scm.com/docs/git-revert): records new commits that reverse earlier ones; `-m parent-number` for a merge commit (what the history proves).
- [githooks](https://git-scm.com/docs/githooks): the hooks directory and `core.hooksPath`; `pre-commit` and `commit-msg` bypassed by `--no-verify`; `pre-push`; `pre-receive` updating none of the refs when it fails (hooks).
- [Pro Git, §8.3 Git Hooks](https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks): client-side hooks "are **not** copied when you clone a repository"; enforce a policy on the server side (hooks).
- [pre-commit](https://pre-commit.com/): `pre-commit install`, `.pre-commit-config.yaml`, `repo: local`, `language: system` renamed `unsupported`, staged contents only, `pre-commit run --all-files`, hooks downloaded on first use (hooks).
- [GitHub Docs: Removing sensitive data from a repository](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository): revoke or rotate the secret first; copies in other clones; `git filter-repo`; force-push; collaborators re-clone or rebase, not merge; commit hashes change (secrets).
- [git-gc](https://git-scm.com/docs/git-gc): "removing unreachable objects", pruned after a grace period of 2 weeks by default (secrets).
- [git-filter-branch](https://git-scm.com/docs/git-filter-branch): the warning that recommends `git filter-repo`, since its "safety and performance issues cannot be backward compatibly fixed"; old objects kept by `refs/original`, the reflog, until `git reflog expire` and `git gc --prune=now` (secrets).
- [gitignore](https://git-scm.com/docs/gitignore): "Files already tracked by Git are not affected"; `git rm --cached` (secrets).
- The `git log`, `git log -S` and `git show` outputs were measured for this lesson with Git 2.47.3 (the `pyite/auto` image) on a small example repository; the labs print their own.
